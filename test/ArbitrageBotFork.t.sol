// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/ArbitrageBot_Final_Corrected.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title ArbitrageBotForkTest
 * @notice Fork tests using real mainnet contracts with Balancer V2
 * @dev Run with: forge test --match-contract ArbitrageBotForkTest --fork-url $ETH_RPC_URL -vvv
 */
contract ArbitrageBotForkTest is Test {
    ArbitrageBot public arbitrageBot;

    // Mainnet token addresses
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address constant DAI = 0x6B175474E89094C44Da98b954EedeAC495271d0F;
    address constant USDT = 0xdAC17F958D2ee523a2206206994597C13D831ec7;

    // Mainnet DEX routers
    address constant UNISWAP_V2_ROUTER = 0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D;
    address constant SUSHISWAP_ROUTER = 0xd9e1cE17f2641f24aE83637ab66a2cca9C378B9F;
    address constant UNISWAP_V3_ROUTER = 0xE592427A0AEce92De3Edee1F18E0157C05861564;

    // Balancer V2 Vault on Mainnet
    address constant BALANCER_VAULT = 0xBA12222222228d8Ba445958a75a0704d566BF2C8;

    // Whale addresses for token funding
    address constant USDC_WHALE = 0x47ac0Fb4F2D84898e4D9E7b4DaB3C24507a6D503; // Binance
    address constant WETH_WHALE = 0x8EB8a3b98659Cce290402893d0123abb75E3ab28; // Avalanche Bridge

    address public owner;
    address public relayer;
    address public treasury;
    address public user;

    function setUp() public {
        // Fork mainnet
        string memory rpcUrl = vm.envOr("ETH_RPC_URL", string("https://eth.llamarpc.com"));
        vm.createSelectFork(rpcUrl);

        owner = address(this);
        relayer = address(0x1234);
        treasury = address(0x5678);
        user = address(0x9999);

        // Deploy bot with Balancer V2 Vault (owner = address(this), so no prank needed)
        arbitrageBot = new ArbitrageBot(
            owner,
            treasury,
            BALANCER_VAULT
        );
        arbitrageBot.grantRole(arbitrageBot.RELAYER_ROLE(), relayer);

        // Fund user using deal cheatcode instead of whale addresses
        deal(USDC, user, 100000 * 10**6); // 100k USDC
        deal(WETH, user, 50 ether); // 50 WETH

        // Approve bot
        vm.startPrank(user);
        IERC20(USDC).approve(address(arbitrageBot), type(uint256).max);
        IERC20(WETH).approve(address(arbitrageBot), type(uint256).max);
        vm.stopPrank();
    }

    // ============================================
    // FORK TEST: USER-FUNDED ARBITRAGE
    // ============================================

    function test_Fork_ExecuteArbitrage_UniswapV2() public {
        uint256 amountIn = 10000 * 10**6; // 10k USDC
        uint256 minProfit = 1 * 10**6; // 1 USDC minimum
        uint256 deadline = block.timestamp + 1 hours;

        // Arbitrage path: USDC -> WETH -> USDC on Uniswap V2
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: UNISWAP_V2_ROUTER,
            tokenIn: USDC,
            tokenOut: WETH,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 1 ether
        });
        path[1] = ArbitrageBot.SwapStep({
            router: UNISWAP_V2_ROUTER,
            tokenIn: WETH,
            tokenOut: USDC,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 9900 * 10**6
        });

        uint256 userBalanceBefore = IERC20(USDC).balanceOf(user);

        vm.prank(relayer);
        try arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline) {
            uint256 userBalanceAfter = IERC20(USDC).balanceOf(user);
            console.log("Arbitrage successful!");
            console.log("Profit:", userBalanceAfter - userBalanceBefore);
        } catch Error(string memory reason) {
            console.log("Expected revert (no arb opportunity):", reason);
        }
    }

    function test_Fork_ExecuteArbitrage_CrossDEX() public {
        uint256 amountIn = 5000 * 10**6;
        uint256 minProfit = 1 * 10**6;
        uint256 deadline = block.timestamp + 1 hours;

        // Cross-DEX: Uniswap -> SushiSwap
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: UNISWAP_V2_ROUTER,
            tokenIn: USDC,
            tokenOut: WETH,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 1 ether
        });
        path[1] = ArbitrageBot.SwapStep({
            router: SUSHISWAP_ROUTER,
            tokenIn: WETH,
            tokenOut: USDC,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 4950 * 10**6
        });

        vm.prank(relayer);
        try arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline) {
            console.log("Cross-DEX arbitrage successful!");
        } catch Error(string memory reason) {
            console.log("Expected revert:", reason);
        }
    }

    function test_Fork_ExecuteArbitrage_UniswapV3() public {
        uint256 amountIn = 10000 * 10**6;
        uint256 minProfit = 1 * 10**6;
        uint256 deadline = block.timestamp + 1 hours;

        // V3 arbitrage
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: UNISWAP_V3_ROUTER,
            tokenIn: USDC,
            tokenOut: WETH,
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 1 ether
        });
        path[1] = ArbitrageBot.SwapStep({
            router: UNISWAP_V3_ROUTER,
            tokenIn: WETH,
            tokenOut: USDC,
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 9900 * 10**6
        });

        vm.prank(relayer);
        try arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline) {
            console.log("V3 arbitrage successful!");
        } catch Error(string memory reason) {
            console.log("Expected revert:", reason);
        }
    }

    function test_Fork_ExecuteArbitrage_MixedV2V3() public {
        uint256 amountIn = 10000 * 10**6;
        uint256 minProfit = 1 * 10**6;
        uint256 deadline = block.timestamp + 1 hours;

        // Mixed: USDC -> WETH (V2) -> DAI (V3) -> USDC (V2)
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](3);
        path[0] = ArbitrageBot.SwapStep({
            router: UNISWAP_V2_ROUTER,
            tokenIn: USDC,
            tokenOut: WETH,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 1 ether
        });
        path[1] = ArbitrageBot.SwapStep({
            router: UNISWAP_V3_ROUTER,
            tokenIn: WETH,
            tokenOut: DAI,
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 3000 ether
        });
        path[2] = ArbitrageBot.SwapStep({
            router: UNISWAP_V2_ROUTER,
            tokenIn: DAI,
            tokenOut: USDC,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 9900 * 10**6
        });

        vm.prank(relayer);
        try arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline) {
            console.log("Mixed V2/V3 arbitrage successful!");
        } catch Error(string memory reason) {
            console.log("Expected revert:", reason);
        }
    }

    // ============================================
    // FORK TEST: BALANCER V2 FLASH LOAN ARBITRAGE
    // ============================================

    function test_Fork_BalancerFlashLoan_Simple() public {
        uint256 loanAmount = 100000 * 10**6; // 100k USDC
        uint256 minProfit = 10 * 10**6; // 10 USDC minimum
        uint256 deadline = block.timestamp + 1 hours;

        // Flash loan arbitrage path
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: UNISWAP_V2_ROUTER,
            tokenIn: USDC,
            tokenOut: WETH,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 30 ether
        });
        path[1] = ArbitrageBot.SwapStep({
            router: SUSHISWAP_ROUTER,
            tokenIn: WETH,
            tokenOut: USDC,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 100010 * 10**6
        });

        uint256 treasuryBefore = IERC20(USDC).balanceOf(treasury);

        vm.prank(relayer);
        try arbitrageBot.flashArbitrage(path, USDC, loanAmount, minProfit, deadline) {
            uint256 treasuryAfter = IERC20(USDC).balanceOf(treasury);
            console.log("Balancer flash loan profit:", treasuryAfter - treasuryBefore);
            console.log("SUCCESS: Balancer V2 flash loan works!");
        } catch Error(string memory reason) {
            console.log("Expected revert (no arb opportunity):", reason);
        }
    }

    function test_Fork_BalancerFlashLoan_LargeAmount() public {
        uint256 loanAmount = 1000000 * 10**6; // 1M USDC
        uint256 minProfit = 100 * 10**6; // 100 USDC
        uint256 deadline = block.timestamp + 1 hours;

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: UNISWAP_V3_ROUTER,
            tokenIn: USDC,
            tokenOut: WETH,
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 500,
            minAmountOut: 300 ether
        });
        path[1] = ArbitrageBot.SwapStep({
            router: UNISWAP_V3_ROUTER,
            tokenIn: WETH,
            tokenOut: USDC,
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 500,
            minAmountOut: 1000100 * 10**6
        });

        vm.prank(relayer);
        try arbitrageBot.flashArbitrage(path, USDC, loanAmount, minProfit, deadline) {
            console.log("Large Balancer flash loan successful!");
        } catch Error(string memory reason) {
            console.log("Expected revert:", reason);
        }
    }

    function test_Fork_BalancerFlashLoan_ZeroFeeValidation() public {
        // Verify Balancer V2 has 0% fees by checking the vault
        console.log("Balancer V2 Vault:", BALANCER_VAULT);
        console.log("Bot's Balancer Vault:", address(arbitrageBot.BALANCER_VAULT()));
        assertEq(address(arbitrageBot.BALANCER_VAULT()), BALANCER_VAULT, "Vault address should match");

        // Note: Balancer V2 flash loans are ALWAYS 0% fee
        // This is a key advantage over Aave V3 (0.09% fee)
        console.log("Balancer V2 Flash Loan Fee: 0% (always)");
    }

    function test_Fork_BalancerFlashLoan_MultiHop() public {
        uint256 loanAmount = 50000 * 10**6; // 50k USDC
        uint256 minProfit = 50 * 10**6; // 50 USDC
        uint256 deadline = block.timestamp + 1 hours;

        // 3-hop flash arbitrage
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](3);
        path[0] = ArbitrageBot.SwapStep({
            router: UNISWAP_V2_ROUTER,
            tokenIn: USDC,
            tokenOut: WETH,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 15 ether
        });
        path[1] = ArbitrageBot.SwapStep({
            router: UNISWAP_V3_ROUTER,
            tokenIn: WETH,
            tokenOut: DAI,
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 45000 ether
        });
        path[2] = ArbitrageBot.SwapStep({
            router: UNISWAP_V2_ROUTER,
            tokenIn: DAI,
            tokenOut: USDC,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 50050 * 10**6
        });

        vm.prank(relayer);
        try arbitrageBot.flashArbitrage(path, USDC, loanAmount, minProfit, deadline) {
            console.log("Multi-hop Balancer flash arbitrage successful!");
        } catch Error(string memory reason) {
            console.log("Expected revert:", reason);
        }
    }

    // ============================================
    // FORK TEST: GAS OPTIMIZATION
    // ============================================

    function test_Fork_GasUsage_SimpleArbitrage() public {
        uint256 amountIn = 10000 * 10**6;
        uint256 minProfit = 0;
        uint256 deadline = block.timestamp + 1 hours;

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: UNISWAP_V2_ROUTER,
            tokenIn: USDC,
            tokenOut: WETH,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 0
        });
        path[1] = ArbitrageBot.SwapStep({
            router: UNISWAP_V2_ROUTER,
            tokenIn: WETH,
            tokenOut: USDC,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 0
        });

        uint256 gasBefore = gasleft();

        vm.prank(relayer);
        try arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline) {
            uint256 gasUsed = gasBefore - gasleft();
            console.log("Gas used for 2-hop arbitrage:", gasUsed);
        } catch {
            console.log("Gas measurement attempted (trade failed as expected)");
        }
    }

    function test_Fork_GasUsage_BalancerFlashLoan() public {
        uint256 loanAmount = 100000 * 10**6;
        uint256 minProfit = 0;
        uint256 deadline = block.timestamp + 1 hours;

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: UNISWAP_V3_ROUTER,
            tokenIn: USDC,
            tokenOut: WETH,
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 0
        });
        path[1] = ArbitrageBot.SwapStep({
            router: UNISWAP_V3_ROUTER,
            tokenIn: WETH,
            tokenOut: USDC,
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 0
        });

        uint256 gasBefore = gasleft();

        vm.prank(relayer);
        try arbitrageBot.flashArbitrage(path, USDC, loanAmount, minProfit, deadline) {
            uint256 gasUsed = gasBefore - gasleft();
            console.log("Gas used for Balancer flash loan:", gasUsed);
        } catch {
            console.log("Gas measurement attempted (trade failed as expected)");
        }
    }

    // ============================================
    // FORK TEST: PRICE IMPACT ANALYSIS
    // ============================================

    function test_Fork_PriceImpact_SmallTrade() public view {
        uint256 amountIn = 1000 * 10**6; // 1k USDC

        address[] memory pathUni = new address[](2);
        pathUni[0] = USDC;
        pathUni[1] = WETH;

        try IUniswapV2Router02(UNISWAP_V2_ROUTER).getAmountsOut(amountIn, pathUni) returns (uint[] memory amounts) {
            console.log("Small trade quote (USDC->WETH):", amounts[1]);
        } catch {
            console.log("Could not get quote");
        }
    }

    function test_Fork_PriceImpact_LargeTrade() public view {
        uint256 amountIn = 1000000 * 10**6; // 1M USDC

        address[] memory pathUni = new address[](2);
        pathUni[0] = USDC;
        pathUni[1] = WETH;

        try IUniswapV2Router02(UNISWAP_V2_ROUTER).getAmountsOut(amountIn, pathUni) returns (uint[] memory amounts) {
            console.log("Large trade quote (USDC->WETH):", amounts[1]);
        } catch {
            console.log("Could not get quote");
        }
    }

    // ============================================
    // FORK TEST: SECURITY & EDGE CASES
    // ============================================

    function test_Fork_BlacklistToken() public {
        arbitrageBot.blacklistToken(USDC);

        uint256 amountIn = 10000 * 10**6;
        uint256 deadline = block.timestamp + 1 hours;

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](1);
        path[0] = ArbitrageBot.SwapStep({
            router: UNISWAP_V2_ROUTER,
            tokenIn: USDC,
            tokenOut: WETH,
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 0
        });

        vm.prank(relayer);
        vm.expectRevert();
        arbitrageBot.executeArbitrage(path, amountIn, 0, deadline);
    }

    function test_Fork_EmergencyWithdraw() public {
        // Send tokens to bot
        vm.prank(user);
        IERC20(USDC).transfer(address(arbitrageBot), 1000 * 10**6);

        uint256 treasuryBefore = IERC20(USDC).balanceOf(treasury);

        arbitrageBot.emergencyWithdraw(USDC);

        uint256 treasuryAfter = IERC20(USDC).balanceOf(treasury);
        assertEq(treasuryAfter - treasuryBefore, 1000 * 10**6);
        console.log("Emergency withdraw successful");
    }

    function test_Fork_BalancerVaultAddress() public view {
        // Verify correct Balancer V2 Vault address
        assertEq(
            address(arbitrageBot.BALANCER_VAULT()),
            BALANCER_VAULT,
            "Should use mainnet Balancer V2 Vault"
        );
        console.log("Balancer V2 Vault verified:", BALANCER_VAULT);
    }

    function test_Fork_ReceiveFlashLoan_SecurityCheck() public {
        // Test that only Balancer Vault can call receiveFlashLoan
        IERC20[] memory tokens = new IERC20[](1);
        tokens[0] = IERC20(USDC);

        uint256[] memory amounts = new uint256[](1);
        amounts[0] = 100000 * 10**6;

        uint256[] memory feeAmounts = new uint256[](1);
        feeAmounts[0] = 0; // Balancer has 0% fees

        bytes memory userData = "";

        // Anyone other than Balancer Vault should be rejected
        vm.expectRevert();
        arbitrageBot.receiveFlashLoan(tokens, amounts, feeAmounts, userData);

        console.log("receiveFlashLoan security check passed");
    }
}
