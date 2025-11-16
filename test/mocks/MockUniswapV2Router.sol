// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "../../src/Interfaces.sol";

contract MockUniswapV2Router is IUniswapV2Router02 {
    uint256 public swapRate = 105; // 105% = 5% profit by default
    bool public shouldFail;

    function setSwapRate(uint256 _rate) external {
        swapRate = _rate;
    }

    function setShouldFail(bool _shouldFail) external {
        shouldFail = _shouldFail;
    }

    function swapExactTokensForTokens(
        uint amountIn,
        uint amountOutMin,
        address[] calldata path,
        address to,
        uint deadline
    ) external override returns (uint[] memory amounts) {
        require(!shouldFail, "MockRouter: Swap failed");
        require(block.timestamp <= deadline, "MockRouter: Expired");
        require(path.length >= 2, "MockRouter: Invalid path");

        amounts = new uint[](2);
        amounts[0] = amountIn;
        amounts[1] = (amountIn * swapRate) / 100;

        require(amounts[1] >= amountOutMin, "MockRouter: Insufficient output");

        IERC20(path[0]).transferFrom(msg.sender, address(this), amountIn);
        IERC20(path[1]).transfer(to, amounts[1]);

        return amounts;
    }

    function getAmountsOut(uint amountIn, address[] calldata path)
        external
        view
        override
        returns (uint[] memory amounts)
    {
        amounts = new uint[](path.length);
        amounts[0] = amountIn;
        for (uint i = 1; i < path.length; i++) {
            amounts[i] = (amounts[i-1] * swapRate) / 100;
        }
        return amounts;
    }
}
