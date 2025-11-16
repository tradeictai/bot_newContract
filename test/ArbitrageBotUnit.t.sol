// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/ArbitrageBot_Final_Corrected.sol";
import "./mocks/MockERC20.sol";
import "./mocks/MockUniswapV2Router.sol";
import "./mocks/MockUniswapV3Router.sol";
import "./mocks/MockBalancerVault.sol";

/**
 * @title ArbitrageBotUnitTest
 * @notice Comprehensive unit tests for ArbitrageBot contract with Balancer V2
 * @dev Tests individual functions in isolation with mocks
 */
contract ArbitrageBotUnitTest is Test {
    ArbitrageBot public arbitrageBot;
    MockERC20 public tokenA;
    MockERC20 public tokenB;
    MockERC20 public tokenC;
    MockUniswapV2Router public mockV2Router;
    MockUniswapV3Router public mockV3Router;
    MockBalancerVault public mockBalancerVault;

    address public owner = address(1);
    address public relayer = address(2);
    address public treasury = address(3);
    address public user = address(4);

    uint256 constant INITIAL_BALANCE = 1000000 ether;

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

    function setUp() public {
        // Deploy mock tokens
        tokenA = new MockERC20("Token A", "TKNA", 18);
        tokenB = new MockERC20("Token B", "TKNB", 18);
        tokenC = new MockERC20("Token C", "TKNC", 18);

        // Deploy mock routers
        mockV2Router = new MockUniswapV2Router();
        mockV3Router = new MockUniswapV3Router();

        // Deploy mock Balancer Vault
        mockBalancerVault = new MockBalancerVault();

        // Deploy ArbitrageBot (as owner)
        vm.startPrank(owner);
        arbitrageBot = new ArbitrageBot(
            owner,
            treasury,
            address(mockBalancerVault)
        );

        // Grant relayer role
        arbitrageBot.grantRole(arbitrageBot.RELAYER_ROLE(), relayer);
        vm.stopPrank();

        // Setup token balances
        tokenA.mint(user, INITIAL_BALANCE);
        tokenB.mint(address(mockV2Router), INITIAL_BALANCE);
        tokenC.mint(address(mockV3Router), INITIAL_BALANCE);
        tokenA.mint(address(mockBalancerVault), INITIAL_BALANCE);

        // Approve routers and bot
        vm.startPrank(user);
        tokenA.approve(address(arbitrageBot), type(uint256).max);
        vm.stopPrank();
    }

    // ============================================
    // CONSTRUCTOR TESTS
    // ============================================

    function test_Constructor() public {
        assertEq(arbitrageBot.treasury(), treasury);
        assertTrue(arbitrageBot.hasRole(arbitrageBot.OWNER_ROLE(), owner));
        assertTrue(arbitrageBot.hasRole(arbitrageBot.RELAYER_ROLE(), owner));
        assertTrue(arbitrageBot.hasRole(arbitrageBot.EMERGENCY_ROLE(), owner));
        assertEq(address(arbitrageBot.BALANCER_VAULT()), address(mockBalancerVault));
    }

    // ============================================
    // EXECUTE ARBITRAGE TESTS (USER-FUNDED)
    // ============================================

    function test_ExecuteArbitrage_Success_SingleSwapV2() public {
        uint256 amountIn = 100 ether;
        uint256 minProfit = 1 ether;
        uint256 deadline = block.timestamp + 1 hours;

        // Setup tokens for arbitrage
        tokenA.mint(address(mockV2Router), INITIAL_BALANCE);

        // Give relayer tokens and approval (relayer is the one calling executeArbitrage)
        tokenA.mint(relayer, INITIAL_BALANCE);
        vm.prank(relayer);
        tokenA.approve(address(arbitrageBot), type(uint256).max);

        // Create swap path (A -> B -> A on V2)
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(mockV2Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 100 ether
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(mockV2Router),
            tokenIn: address(tokenB),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 105 ether
        });

        uint256 relayerBalanceBefore = tokenA.balanceOf(relayer);

        vm.prank(relayer);
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);

        uint256 relayerBalanceAfter = tokenA.balanceOf(relayer);
        assertTrue(relayerBalanceAfter > relayerBalanceBefore, "Relayer should profit");
    }

    function test_ExecuteArbitrage_Success_SingleSwapV3() public {
        uint256 amountIn = 100 ether;
        uint256 minProfit = 1 ether;
        uint256 deadline = block.timestamp + 1 hours;

        tokenA.mint(address(mockV3Router), INITIAL_BALANCE);

        // Give relayer tokens and approval
        tokenA.mint(relayer, INITIAL_BALANCE);
        vm.prank(relayer);
        tokenA.approve(address(arbitrageBot), type(uint256).max);

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(mockV3Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenC),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 100 ether
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(mockV3Router),
            tokenIn: address(tokenC),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 103 ether
        });

        uint256 relayerBalanceBefore = tokenA.balanceOf(relayer);

        vm.prank(relayer);
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);

        uint256 relayerBalanceAfter = tokenA.balanceOf(relayer);
        assertTrue(relayerBalanceAfter > relayerBalanceBefore, "Relayer should profit");
    }

    function test_ExecuteArbitrage_RevertWhen_NotRelayer() public {
        uint256 amountIn = 100 ether;
        uint256 minProfit = 1 ether;
        uint256 deadline = block.timestamp + 1 hours;

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](1);
        path[0] = ArbitrageBot.SwapStep({
            router: address(mockV2Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 100 ether
        });

        vm.prank(user);
        vm.expectRevert();
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);
    }

    function test_ExecuteArbitrage_RevertWhen_DeadlineExpired() public {
        uint256 amountIn = 100 ether;
        uint256 minProfit = 1 ether;
        uint256 deadline = block.timestamp - 1;

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](1);
        path[0] = ArbitrageBot.SwapStep({
            router: address(mockV2Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 100 ether
        });

        vm.prank(relayer);
        vm.expectRevert(
            abi.encodeWithSelector(
                ArbitrageBot.DeadlineExpired.selector,
                deadline,
                block.timestamp
            )
        );
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);
    }

    function test_ExecuteArbitrage_RevertWhen_InvalidAmount() public {
        uint256 amountIn = 0;
        uint256 minProfit = 1 ether;
        uint256 deadline = block.timestamp + 1 hours;

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](1);
        path[0] = ArbitrageBot.SwapStep({
            router: address(mockV2Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 100 ether
        });

        vm.prank(relayer);
        vm.expectRevert(ArbitrageBot.InvalidAmount.selector);
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);
    }

    function test_ExecuteArbitrage_RevertWhen_EmptyPath() public {
        uint256 amountIn = 100 ether;
        uint256 minProfit = 1 ether;
        uint256 deadline = block.timestamp + 1 hours;

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](0);

        vm.prank(relayer);
        vm.expectRevert(
            abi.encodeWithSelector(
                ArbitrageBot.InvalidPath.selector,
                "Path cannot be empty"
            )
        );
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);
    }

    function test_ExecuteArbitrage_RevertWhen_TokenBlacklisted() public {
        uint256 amountIn = 100 ether;
        uint256 minProfit = 1 ether;
        uint256 deadline = block.timestamp + 1 hours;

        // Blacklist tokenA
        vm.prank(owner);
        arbitrageBot.blacklistToken(address(tokenA));

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](1);
        path[0] = ArbitrageBot.SwapStep({
            router: address(mockV2Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 100 ether
        });

        vm.prank(relayer);
        vm.expectRevert(
            abi.encodeWithSelector(ArbitrageBot.TokenBlacklisted.selector, address(tokenA))
        );
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);
    }

    function test_ExecuteArbitrage_RevertWhen_Paused() public {
        uint256 amountIn = 100 ether;
        uint256 minProfit = 1 ether;
        uint256 deadline = block.timestamp + 1 hours;

        // Pause contract
        vm.prank(owner);
        arbitrageBot.pause();

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](1);
        path[0] = ArbitrageBot.SwapStep({
            router: address(mockV2Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 100 ether
        });

        vm.prank(relayer);
        vm.expectRevert();
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);
    }

    // ============================================
    // FLASH ARBITRAGE TESTS (BALANCER V2)
    // ============================================

    function test_FlashArbitrage_Success() public {
        uint256 loanAmount = 100 ether;
        uint256 minProfit = 1 ether;
        uint256 deadline = block.timestamp + 1 hours;

        // Setup tokens for flash loan
        tokenA.mint(address(mockV3Router), INITIAL_BALANCE);

        // Create profitable path
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(mockV3Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenC),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 100 ether
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(mockV3Router),
            tokenIn: address(tokenC),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 105 ether
        });

        vm.prank(relayer);
        arbitrageBot.flashArbitrage(path, address(tokenA), loanAmount, minProfit, deadline);

        // Check treasury received profit
        assertTrue(tokenA.balanceOf(treasury) > 0, "Treasury should receive profit");
    }

    function test_FlashArbitrage_RevertWhen_InvalidLoanToken() public {
        uint256 loanAmount = 100 ether;
        uint256 minProfit = 1 ether;
        uint256 deadline = block.timestamp + 1 hours;

        // Path starts with wrong token
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](1);
        path[0] = ArbitrageBot.SwapStep({
            router: address(mockV2Router),
            tokenIn: address(tokenB), // Wrong token!
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 100 ether
        });

        vm.prank(relayer);
        vm.expectRevert(
            abi.encodeWithSelector(
                ArbitrageBot.InvalidPath.selector,
                "Path must start with loan token"
            )
        );
        arbitrageBot.flashArbitrage(path, address(tokenA), loanAmount, minProfit, deadline);
    }

    function test_FlashArbitrage_RevertWhen_BlacklistedToken() public {
        uint256 loanAmount = 100 ether;
        uint256 minProfit = 1 ether;
        uint256 deadline = block.timestamp + 1 hours;

        // Blacklist loan token
        vm.prank(owner);
        arbitrageBot.blacklistToken(address(tokenA));

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](1);
        path[0] = ArbitrageBot.SwapStep({
            router: address(mockV2Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 100 ether
        });

        vm.prank(relayer);
        vm.expectRevert(
            abi.encodeWithSelector(ArbitrageBot.TokenBlacklisted.selector, address(tokenA))
        );
        arbitrageBot.flashArbitrage(path, address(tokenA), loanAmount, minProfit, deadline);
    }

    function test_ReceiveFlashLoan_RevertWhen_NotBalancerVault() public {
        IERC20[] memory tokens = new IERC20[](1);
        tokens[0] = IERC20(address(tokenA));

        uint256[] memory amounts = new uint256[](1);
        amounts[0] = 100 ether;

        uint256[] memory feeAmounts = new uint256[](1);
        feeAmounts[0] = 0;

        bytes memory userData = "";

        vm.prank(user);
        vm.expectRevert(ArbitrageBot.FlashloanCallbackNotFromVault.selector);
        arbitrageBot.receiveFlashLoan(tokens, amounts, feeAmounts, userData);
    }

    // ============================================
    // ADMIN FUNCTION TESTS
    // ============================================

    function test_Pause_Success() public {
        vm.prank(owner);
        arbitrageBot.pause();
        assertTrue(arbitrageBot.paused());
    }

    function test_Unpause_Success() public {
        vm.prank(owner);
        arbitrageBot.pause();

        vm.prank(owner);
        arbitrageBot.unpause();
        assertFalse(arbitrageBot.paused());
    }

    function test_UpdateTreasury_Success() public {
        address newTreasury = address(99);

        vm.prank(owner);
        arbitrageBot.updateTreasury(newTreasury);

        assertEq(arbitrageBot.treasury(), newTreasury);
    }

    function test_BlacklistToken_Success() public {
        vm.prank(owner);
        arbitrageBot.blacklistToken(address(tokenA));

        assertTrue(arbitrageBot.blacklistedTokens(address(tokenA)));
    }

    function test_EmergencyWithdraw_Success() public {
        uint256 amount = 100 ether;
        tokenA.mint(address(arbitrageBot), amount);

        vm.prank(owner);
        arbitrageBot.emergencyWithdraw(address(tokenA));

        assertEq(tokenA.balanceOf(treasury), amount);
        assertEq(tokenA.balanceOf(address(arbitrageBot)), 0);
    }

    function test_EmergencyWithdraw_RevertWhen_NotOwner() public {
        vm.prank(user);
        vm.expectRevert();
        arbitrageBot.emergencyWithdraw(address(tokenA));
    }

    // ============================================
    // EDGE CASE TESTS
    // ============================================

    function testFuzz_ExecuteArbitrage_DifferentAmounts(uint256 amount) public {
        // Ensure amount is large enough to generate at least 1 ether profit with 5% gain
        vm.assume(amount >= 20 ether && amount < INITIAL_BALANCE / 2);

        uint256 minProfit = 1 ether;
        uint256 deadline = block.timestamp + 1 hours;

        tokenA.mint(address(mockV2Router), INITIAL_BALANCE);

        // Give relayer tokens and approval
        tokenA.mint(relayer, INITIAL_BALANCE);
        vm.prank(relayer);
        tokenA.approve(address(arbitrageBot), type(uint256).max);

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(mockV2Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: amount
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(mockV2Router),
            tokenIn: address(tokenB),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: (amount * 105) / 100
        });

        uint256 relayerBalanceBefore = tokenA.balanceOf(relayer);

        vm.prank(relayer);
        arbitrageBot.executeArbitrage(path, amount, minProfit, deadline);

        uint256 relayerBalanceAfter = tokenA.balanceOf(relayer);
        assertTrue(relayerBalanceAfter > relayerBalanceBefore, "Should be profitable");
    }
}
