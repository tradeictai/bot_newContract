// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// =================================================================================
// OPENZEPPELIN IMPORTS
// =================================================================================
import {AccessControl} from "lib/openzeppelin-contracts/contracts/access/AccessControl.sol";
import {Pausable} from "lib/openzeppelin-contracts/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "lib/openzeppelin-contracts/contracts/utils/ReentrancyGuard.sol";
import {SafeERC20} from "lib/openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC20} from "lib/openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {IUniswapV2Router02, ISwapRouter, IVault, IFlashLoanRecipient} from "./Interfaces.sol";

/**
 * @title ArbitrageBot (Balancer V2 Flash Loan Model)
 * @author Sanjay Sen
 * @notice This contract executes arbitrage trades via two distinct methods:
 * 1. User-Funded: Pulls capital directly from the user's wallet for a trade (executeArbitrage).
 * 2. Flash Loans: Uses capital from Balancer V2 (flashArbitrage).
 * It relies on a smart off-chain bot for opportunity discovery and private transaction submission.
 */
contract ArbitrageBot is AccessControl, Pausable, ReentrancyGuard, IFlashLoanRecipient {
    using SafeERC20 for IERC20;

    //================================================================================
    // Roles & Constants
    //================================================================================
    bytes32 public constant OWNER_ROLE = keccak256("OWNER_ROLE");
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");
    bytes32 public constant EMERGENCY_ROLE = keccak256("EMERGENCY_ROLE");
    bytes32 public constant RELAYER_ROLE = keccak256("RELAYER_ROLE");

    IVault public immutable BALANCER_VAULT;

    //================================================================================
    // State Variables
    //================================================================================
    address public treasury;
    mapping(address => bool) public blacklistedTokens;

    //================================================================================
    // Structs & Enums
    //================================================================================
    enum DexType { UniswapV2, UniswapV3 }

    struct SwapStep {
        address router;
        address tokenIn;
        address tokenOut;
        DexType dexType;
        uint24 fee;
        uint256 minAmountOut;
    }

    //================================================================================
    // Custom Errors
    //================================================================================
    error DeadlineExpired(uint256 deadline, uint256 currentTime);
    error InsufficientProfit(uint256 required, uint256 actual);
    error TradeUnprofitable();
    error UnauthorizedCaller(address caller);
    error InvalidAmount();
    error TokenBlacklisted(address token);
    error FlashloanCallbackNotFromVault();
    error InvalidFlashloanParams();
    error InvalidPath(string reason);
    error SwapFailed(string reason);
    error RepaymentFailed();

    //================================================================================
    // Events
    //================================================================================
    event ArbitrageExecuted(
        bytes32 indexed tradeId,
        address indexed executor,
        address indexed tokenIn,
        uint256 amountIn,
        uint256 profit
    );
    event FlashArbitrageExecuted(
        bytes32 indexed tradeId,
        address indexed executor,
        address indexed loanToken,
        uint256 loanAmount,
        uint256 profit
    );
    event TreasuryUpdated(address indexed newTreasury);
    event TokenBlacklistedEvent(address indexed token);

    //================================================================================
    // Constructor
    //================================================================================
    constructor(
        address _initialOwner,
        address _treasury,
        address _balancerVault
    ) {
        _grantRole(DEFAULT_ADMIN_ROLE, _initialOwner);
        _grantRole(OWNER_ROLE, _initialOwner);
        _grantRole(OPERATOR_ROLE, _initialOwner);
        _grantRole(EMERGENCY_ROLE, _initialOwner);
        _grantRole(RELAYER_ROLE, _initialOwner);

        treasury = _treasury;
        BALANCER_VAULT = IVault(_balancerVault);
    }

    //================================================================================
    // Execution Path 1: User-Funded Arbitrage
    //================================================================================
    /**
     * @notice Executes an arbitrage trade by pulling funds directly from the caller's wallet.
     * @dev The caller (msg.sender) must have pre-approved this contract to spend amountIn of the initial token.
     * @param path The sequence of swaps to perform, including minAmountOut for each step.
     * @param amountIn The amount of the first token to use for the trade.
     * @param minProfit The minimum profit (in the first token) required.
     * @param deadline The timestamp after which the transaction will revert.
     */
    function executeArbitrage(
        SwapStep[] calldata path,
        uint256 amountIn,
        uint256 minProfit,
        uint256 deadline
    )
        external
        whenNotPaused
        nonReentrant
        onlyRole(RELAYER_ROLE)
    {
        if (block.timestamp > deadline) revert DeadlineExpired(deadline, block.timestamp);
        if (amountIn == 0) revert InvalidAmount();
        if (path.length < 1) revert InvalidPath("Path cannot be empty");

        address tokenIn = path[0].tokenIn;
        if (blacklistedTokens[tokenIn]) revert TokenBlacklisted(tokenIn);

        // Step 1: Pull funds from the user's wallet to this contract
        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);

        // Step 2: Execute the swaps
        uint256 finalAmount = _executeSwaps(path, amountIn);

        // Step 3: Profit Validation (Slippage is handled per-swap)
        uint256 actualProfit = finalAmount - amountIn;
        if (finalAmount <= amountIn || actualProfit < minProfit) {
            revert InsufficientProfit(minProfit, actualProfit);
        }

        // Step 4: Return the principal and profit to the user
        IERC20(tokenIn).safeTransfer(msg.sender, finalAmount);

        emit ArbitrageExecuted(
            keccak256(abi.encode(path, amountIn, deadline)),
            msg.sender,
            tokenIn,
            amountIn,
            actualProfit
        );
    }

    //================================================================================
    // Execution Path 2: Flash Loan Arbitrage (Balancer V2)
    //================================================================================
    function flashArbitrage(
        SwapStep[] calldata path,
        address loanToken,
        uint256 loanAmount,
        uint256 minProfit,
        uint256 deadline
    )
        external
        whenNotPaused
        nonReentrant
        onlyRole(RELAYER_ROLE)
    {
        if (block.timestamp > deadline) revert DeadlineExpired(deadline, block.timestamp);
        if (loanAmount == 0) revert InvalidAmount();
        if (path.length < 1) revert InvalidPath("Path cannot be empty");
        if (path[0].tokenIn != loanToken) revert InvalidPath("Path must start with loan token");
        if (blacklistedTokens[loanToken]) revert TokenBlacklisted(loanToken);

        // Prepare flash loan parameters
        IERC20[] memory tokens = new IERC20[](1);
        tokens[0] = IERC20(loanToken);

        uint256[] memory amounts = new uint256[](1);
        amounts[0] = loanAmount;

        bytes memory userData = abi.encode(path, msg.sender, minProfit, deadline);

        // Request flash loan from Balancer V2
        BALANCER_VAULT.flashLoan(
            IFlashLoanRecipient(address(this)),
            tokens,
            amounts,
            userData
        );
    }

    /**
     * @notice Callback function called by Balancer V2 Vault during flash loan
     * @dev This function is called by the Balancer Vault and executes the arbitrage
     */
    function receiveFlashLoan(
        IERC20[] memory tokens,
        uint256[] memory amounts,
        uint256[] memory feeAmounts,
        bytes memory userData
    ) external override {
        // Security: Only Balancer Vault can call this
        if (msg.sender != address(BALANCER_VAULT)) revert FlashloanCallbackNotFromVault();

        // Decode parameters
        (SwapStep[] memory path, address executor, uint256 minProfit, uint256 deadline) = abi.decode(
            userData, (SwapStep[], address, uint256, uint256)
        );

        if (path.length == 0) revert InvalidFlashloanParams();
        if (block.timestamp > deadline) revert DeadlineExpired(deadline, block.timestamp);

        address loanToken = address(tokens[0]);
        uint256 loanAmount = amounts[0];
        uint256 flashLoanFee = feeAmounts[0];

        // Execute arbitrage swaps
        uint256 finalAmount = _executeSwaps(path, loanAmount);

        // Calculate amounts
        uint256 amountToRepay = loanAmount + flashLoanFee;
        uint256 actualProfit = finalAmount - amountToRepay;

        // Validate profitability
        if (finalAmount < amountToRepay) {
            revert InsufficientProfit(amountToRepay, finalAmount);
        }
        if (actualProfit < minProfit) {
            revert InsufficientProfit(minProfit, actualProfit);
        }

        // Send profit to treasury
        if (actualProfit > 0) {
            IERC20(loanToken).safeTransfer(treasury, actualProfit);
        }

        // Repay flash loan (Balancer pulls the funds)
        // Note: Balancer V2 has 0% flash loan fees, but we handle it for future compatibility
        IERC20(loanToken).safeTransfer(address(BALANCER_VAULT), amountToRepay);

        emit FlashArbitrageExecuted(
            keccak256(userData),
            executor,
            loanToken,
            loanAmount,
            actualProfit
        );
    }

    //================================================================================
    // Core Internal Logic (Shared by both execution paths)
    //================================================================================
    function _executeSwaps(SwapStep[] memory path, uint256 initialAmount) internal returns (uint256) {
        uint256 currentAmount = initialAmount;
        for (uint i = 0; i < path.length; i++) {
            SwapStep memory step = path[i];

            if (blacklistedTokens[step.tokenOut]) revert TokenBlacklisted(step.tokenOut);

            IERC20(step.tokenIn).approve(step.router, currentAmount);

            if (step.dexType == DexType.UniswapV2) {
                address[] memory route = new address[](2);
                route[0] = step.tokenIn;
                route[1] = step.tokenOut;
                uint[] memory amounts = IUniswapV2Router02(step.router).swapExactTokensForTokens(
                    currentAmount,
                    step.minAmountOut,
                    route,
                    address(this),
                    block.timestamp
                );
                currentAmount = amounts[1];
            } else if (step.dexType == DexType.UniswapV3) {
                ISwapRouter.ExactInputSingleParams memory v3Params = ISwapRouter.ExactInputSingleParams({
                    tokenIn: step.tokenIn,
                    tokenOut: step.tokenOut,
                    fee: step.fee,
                    recipient: address(this),
                    deadline: block.timestamp,
                    amountIn: currentAmount,
                    amountOutMinimum: step.minAmountOut,
                    sqrtPriceLimitX96: 0
                });
                currentAmount = ISwapRouter(step.router).exactInputSingle(v3Params);
            } else {
                revert SwapFailed("Unsupported DEX type");
            }

            if (currentAmount == 0) revert SwapFailed("Received zero output from swap");
        }
        return currentAmount;
    }

    //================================================================================
    // Admin & Emergency Functions
    //================================================================================
    function pause() public onlyRole(EMERGENCY_ROLE) { _pause(); }
    function unpause() public onlyRole(EMERGENCY_ROLE) { _unpause(); }

    function emergencyWithdraw(address tokenAddress) external onlyRole(OWNER_ROLE) {
        uint256 balance = IERC20(tokenAddress).balanceOf(address(this));
        if (balance > 0) {
            IERC20(tokenAddress).safeTransfer(treasury, balance);
        }
    }

    function updateTreasury(address _newTreasury) external onlyRole(OWNER_ROLE) {
        treasury = _newTreasury;
        emit TreasuryUpdated(_newTreasury);
    }

    function blacklistToken(address _token) external onlyRole(EMERGENCY_ROLE) {
        blacklistedTokens[_token] = true;
        emit TokenBlacklistedEvent(_token);
    }
}
