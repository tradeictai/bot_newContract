// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/ArbitrageBot_Final_Corrected.sol";
import "./mocks/MockERC20.sol";
import "./mocks/MockUniswapV2Router.sol";
import "./mocks/MockUniswapV3Router.sol";
import "./mocks/MockBalancerVault.sol";

/**
 * @title ArbitrageBotIntegrationTest
 * @notice Integration tests for ArbitrageBot with Balancer V2
 * @dev Tests end-to-end workflows with multiple swaps and protocols
 */
contract ArbitrageBotIntegrationTest is Test {
    ArbitrageBot public arbitrageBot;
    MockERC20 public tokenA;
    MockERC20 public tokenB;
    MockERC20 public tokenC;
    MockERC20 public tokenD;
    MockUniswapV2Router public v2RouterA;
    MockUniswapV2Router public v2RouterB;
    MockUniswapV3Router public v3Router;
    MockBalancerVault public balancerVault;

    address public owner = address(1);
    address public relayer = address(2);
    address public treasury = address(3);
    address public user = address(4);

    uint256 constant INITIAL_BALANCE = 10000000 ether;

    function setUp() public {
        // Deploy tokens
        tokenA = new MockERC20("USDC", "USDC", 6);
        tokenB = new MockERC20("WETH", "WETH", 18);
        tokenC = new MockERC20("DAI", "DAI", 18);
        tokenD = new MockERC20("USDT", "USDT", 6);

        // Deploy routers with different rates
        v2RouterA = new MockUniswapV2Router();
        v2RouterA.setSwapRate(102); // 2% gain

        v2RouterB = new MockUniswapV2Router();
        v2RouterB.setSwapRate(103); // 3% gain

        v3Router = new MockUniswapV3Router();
        v3Router.setSwapRate(104); // 4% gain

        // Deploy Balancer Vault
        balancerVault = new MockBalancerVault();

        // Deploy bot and grant roles (using startPrank for persistence)
        vm.startPrank(owner);
        arbitrageBot = new ArbitrageBot(owner, treasury, address(balancerVault));
        arbitrageBot.grantRole(arbitrageBot.RELAYER_ROLE(), relayer);
        vm.stopPrank();

        // Setup liquidity in routers
        tokenB.mint(address(v2RouterA), INITIAL_BALANCE);
        tokenC.mint(address(v2RouterB), INITIAL_BALANCE);
        tokenD.mint(address(v3Router), INITIAL_BALANCE);
        tokenA.mint(address(v2RouterA), INITIAL_BALANCE);
        tokenA.mint(address(v2RouterB), INITIAL_BALANCE);
        tokenA.mint(address(v3Router), INITIAL_BALANCE);
        tokenA.mint(address(balancerVault), INITIAL_BALANCE);

        // Add more token liquidity for complex swaps
        tokenB.mint(address(v3Router), INITIAL_BALANCE);
        tokenC.mint(address(v3Router), INITIAL_BALANCE);
        tokenB.mint(address(v2RouterB), INITIAL_BALANCE);
        tokenD.mint(address(v2RouterB), INITIAL_BALANCE);

        // Fund relayer (who calls executeArbitrage) and approve
        tokenA.mint(relayer, INITIAL_BALANCE);
        vm.prank(relayer);
        tokenA.approve(address(arbitrageBot), type(uint256).max);
    }

    // ============================================
    // MULTI-SWAP INTEGRATION TESTS
    // ============================================

    function test_Integration_MultiSwap_V2Only() public {
        uint256 amountIn = 1000 * 10**6; // 1000 USDC
        uint256 minProfit = 10 * 10**6; // 10 USDC minimum profit
        uint256 deadline = block.timestamp + 1 hours;

        // Create 3-hop arbitrage: USDC -> WETH -> DAI -> USDC
        // v2RouterA: 102%, v2RouterB: 103%
        // 1000 -> 1020 -> 1050.6 -> 1071.612
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](3);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 0 // No slippage check for integration test
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(v2RouterB),
            tokenIn: address(tokenB),
            tokenOut: address(tokenC),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 0
        });
        path[2] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenC),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 0
        });

        uint256 relayerBalanceBefore = tokenA.balanceOf(relayer);

        vm.prank(relayer);
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);

        uint256 relayerBalanceAfter = tokenA.balanceOf(relayer);
        uint256 profit = relayerBalanceAfter - relayerBalanceBefore;

        assertTrue(profit >= minProfit, "Should meet minimum profit");
        console.log("Profit from 3-hop V2 arbitrage:", profit);
    }

    function test_Integration_MultiSwap_V3Only() public {
        uint256 amountIn = 1000 * 10**6;
        uint256 minProfit = 10 * 10**6;
        uint256 deadline = block.timestamp + 1 hours;

        // Create 2-hop V3 arbitrage
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v3Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenD),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 500,
            minAmountOut: 1000 * 10**6
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(v3Router),
            tokenIn: address(tokenD),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 500,
            minAmountOut: 1040 * 10**6
        });

        uint256 relayerBalanceBefore = tokenA.balanceOf(relayer);

        vm.prank(relayer);
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);

        uint256 relayerBalanceAfter = tokenA.balanceOf(relayer);
        uint256 profit = relayerBalanceAfter - relayerBalanceBefore;

        assertTrue(profit >= minProfit, "Should meet minimum profit");
        console.log("Profit from V3 arbitrage:", profit);
    }

    function test_Integration_MixedV2V3Swaps() public {
        uint256 amountIn = 1000 * 10**6;
        uint256 minProfit = 10 * 10**6;
        uint256 deadline = block.timestamp + 1 hours;

        // Mix V2 and V3: USDC -> WETH (V2) -> DAI (V3) -> USDC (V2)
        // v2RouterA: 102%, v3Router: 104%, v2RouterB: 103%
        // 1000 -> 1020 -> 1060.8 -> 1092.624
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](3);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 0
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(v3Router),
            tokenIn: address(tokenB),
            tokenOut: address(tokenC),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 0
        });
        path[2] = ArbitrageBot.SwapStep({
            router: address(v2RouterB),
            tokenIn: address(tokenC),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 0
        });

        uint256 relayerBalanceBefore = tokenA.balanceOf(relayer);

        vm.prank(relayer);
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);

        uint256 relayerBalanceAfter = tokenA.balanceOf(relayer);
        uint256 profit = relayerBalanceAfter - relayerBalanceBefore;

        assertTrue(profit >= minProfit, "Should meet minimum profit");
        console.log("Profit from mixed V2/V3 arbitrage:", profit);
    }

    // ============================================
    // FLASH LOAN INTEGRATION TESTS (BALANCER V2)
    // ============================================

    function test_Integration_BalancerFlashLoan_SimpleArbitrage() public {
        uint256 loanAmount = 10000 * 10**6; // 10,000 USDC
        uint256 minProfit = 50 * 10**6; // 50 USDC minimum profit
        uint256 deadline = block.timestamp + 1 hours;

        // Create profitable path
        // v3Router: 104%
        // 10000 -> 10400 -> 10816
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v3Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 0
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(v3Router),
            tokenIn: address(tokenB),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 0
        });

        uint256 treasuryBalanceBefore = tokenA.balanceOf(treasury);

        vm.prank(relayer);
        arbitrageBot.flashArbitrage(path, address(tokenA), loanAmount, minProfit, deadline);

        uint256 treasuryBalanceAfter = tokenA.balanceOf(treasury);
        uint256 profit = treasuryBalanceAfter - treasuryBalanceBefore;

        assertTrue(profit >= minProfit, "Treasury should receive profit");
        console.log("Profit from Balancer flash loan:", profit);
    }

    function test_Integration_BalancerFlashLoan_MultiHop() public {
        uint256 loanAmount = 5000 * 10**6;
        uint256 minProfit = 25 * 10**6;
        uint256 deadline = block.timestamp + 1 hours;

        // 4-hop flash loan arbitrage
        // v2RouterA: 102%, v3Router: 104%, v2RouterB: 103%, v3Router: 104%
        // 5000 -> 5100 -> 5304 -> 5463.12 -> 5681.6448
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](4);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 0
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(v3Router),
            tokenIn: address(tokenB),
            tokenOut: address(tokenC),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 0
        });
        path[2] = ArbitrageBot.SwapStep({
            router: address(v2RouterB),
            tokenIn: address(tokenC),
            tokenOut: address(tokenD),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 0
        });
        path[3] = ArbitrageBot.SwapStep({
            router: address(v3Router),
            tokenIn: address(tokenD),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 500,
            minAmountOut: 0
        });

        uint256 treasuryBalanceBefore = tokenA.balanceOf(treasury);

        vm.prank(relayer);
        arbitrageBot.flashArbitrage(path, address(tokenA), loanAmount, minProfit, deadline);

        uint256 treasuryBalanceAfter = tokenA.balanceOf(treasury);
        assertTrue(treasuryBalanceAfter > treasuryBalanceBefore, "Should be profitable");
        console.log("Multi-hop Balancer flash profit:", treasuryBalanceAfter - treasuryBalanceBefore);
    }

    function test_Integration_BalancerFlashLoan_ZeroFee() public {
        // Test that Balancer V2 has 0% flash loan fees
        uint256 loanAmount = 10000 * 10**6;
        uint256 minProfit = 1 * 10**6; // Very small profit acceptable due to 0% fees
        uint256 deadline = block.timestamp + 1 hours;

        // Minimal profit path - only possible with 0% fees
        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 10000 * 10**6
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenB),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 10020 * 10**6 // Just 0.2% profit
        });

        vm.prank(relayer);
        arbitrageBot.flashArbitrage(path, address(tokenA), loanAmount, minProfit, deadline);

        // Should succeed with minimal profit thanks to 0% Balancer fees
        assertTrue(tokenA.balanceOf(treasury) > 0, "Should profit with 0% fees");
    }

    // ============================================
    // STRESS TESTS
    // ============================================

    function test_Integration_LargeAmountArbitrage() public {
        uint256 amountIn = 100000 * 10**6; // 100k USDC
        uint256 minProfit = 1000 * 10**6; // 1k USDC profit
        uint256 deadline = block.timestamp + 1 hours;

        // Mint additional tokens for relayer
        tokenA.mint(relayer, INITIAL_BALANCE);

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 100000 * 10**6
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(v2RouterB),
            tokenIn: address(tokenB),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 102000 * 10**6
        });

        uint256 relayerBalanceBefore = tokenA.balanceOf(relayer);

        vm.prank(relayer);
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);

        uint256 relayerBalanceAfter = tokenA.balanceOf(relayer);
        assertTrue(relayerBalanceAfter > relayerBalanceBefore, "Should handle large amounts");
    }

    function test_Integration_ConsecutiveArbitrages() public {
        uint256 amountIn = 1000 * 10**6;
        uint256 minProfit = 10 * 10**6;
        uint256 deadline = block.timestamp + 1 hours;

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 1000 * 10**6
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenB),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 1020 * 10**6
        });

        // Execute 3 consecutive arbitrages
        for (uint i = 0; i < 3; i++) {
            uint256 balanceBefore = tokenA.balanceOf(relayer);

            vm.prank(relayer);
            arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);

            uint256 balanceAfter = tokenA.balanceOf(relayer);
            assertTrue(balanceAfter > balanceBefore, "Each trade should be profitable");
        }
    }

    // ============================================
    // FAILURE SCENARIO TESTS
    // ============================================

    function test_Integration_SwapFailure_RevertsCorrectly() public {
        uint256 amountIn = 1000 * 10**6;
        uint256 minProfit = 10 * 10**6;
        uint256 deadline = block.timestamp + 1 hours;

        // Make second router fail
        v2RouterB.setShouldFail(true);

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 1000 * 10**6
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(v2RouterB),
            tokenIn: address(tokenB),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 1020 * 10**6
        });

        vm.prank(relayer);
        vm.expectRevert();
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);
    }

    function test_Integration_BalancerFlashLoan_InsufficientProfit() public {
        uint256 loanAmount = 10000 * 10**6;
        uint256 minProfit = 5000 * 10**6; // Unrealistically high
        uint256 deadline = block.timestamp + 1 hours;

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v3Router),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 10000 * 10**6
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(v3Router),
            tokenIn: address(tokenB),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV3,
            fee: 3000,
            minAmountOut: 10400 * 10**6
        });

        vm.prank(relayer);
        vm.expectRevert();
        arbitrageBot.flashArbitrage(path, address(tokenA), loanAmount, minProfit, deadline);
    }

    function test_Integration_BalancerFlashLoan_VaultFailure() public {
        uint256 loanAmount = 10000 * 10**6;
        uint256 minProfit = 10 * 10**6;
        uint256 deadline = block.timestamp + 1 hours;

        // Make Balancer Vault fail
        balancerVault.setShouldFail(true);

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 10000 * 10**6
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenB),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 10200 * 10**6
        });

        vm.prank(relayer);
        vm.expectRevert();
        arbitrageBot.flashArbitrage(path, address(tokenA), loanAmount, minProfit, deadline);
    }

    // ============================================
    // ROLE & ACCESS CONTROL INTEGRATION
    // ============================================

    function test_Integration_OnlyRelayerCanExecute() public {
        uint256 amountIn = 1000 * 10**6;
        uint256 minProfit = 10 * 10**6;
        uint256 deadline = block.timestamp + 1 hours;

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](1);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 1000 * 10**6
        });

        // User without role cannot execute
        vm.prank(user);
        vm.expectRevert();
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);

        // Same for flash loans
        vm.prank(user);
        vm.expectRevert();
        arbitrageBot.flashArbitrage(path, address(tokenA), amountIn, minProfit, deadline);
    }

    function test_Integration_PauseStopsAllOperations() public {
        uint256 amountIn = 1000 * 10**6;
        uint256 minProfit = 10 * 10**6;
        uint256 deadline = block.timestamp + 1 hours;

        ArbitrageBot.SwapStep[] memory path = new ArbitrageBot.SwapStep[](2);
        path[0] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 1000 * 10**6
        });
        path[1] = ArbitrageBot.SwapStep({
            router: address(v2RouterA),
            tokenIn: address(tokenB),
            tokenOut: address(tokenA),
            dexType: ArbitrageBot.DexType.UniswapV2,
            fee: 0,
            minAmountOut: 1020 * 10**6
        });

        // Pause contract
        vm.prank(owner);
        arbitrageBot.pause();

        // Both operations should revert
        vm.prank(relayer);
        vm.expectRevert();
        arbitrageBot.executeArbitrage(path, amountIn, minProfit, deadline);

        vm.prank(relayer);
        vm.expectRevert();
        arbitrageBot.flashArbitrage(path, address(tokenA), amountIn, minProfit, deadline);
    }
}
