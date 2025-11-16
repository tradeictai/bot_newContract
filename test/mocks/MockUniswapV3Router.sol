// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "../../src/Interfaces.sol";

contract MockUniswapV3Router is ISwapRouter {
    uint256 public swapRate = 103; // 103% = 3% profit by default
    bool public shouldFail;

    function setSwapRate(uint256 _rate) external {
        swapRate = _rate;
    }

    function setShouldFail(bool _shouldFail) external {
        shouldFail = _shouldFail;
    }

    function exactInputSingle(ExactInputSingleParams calldata params)
        external
        payable
        override
        returns (uint256 amountOut)
    {
        require(!shouldFail, "MockRouter: Swap failed");
        require(block.timestamp <= params.deadline, "MockRouter: Expired");

        amountOut = (params.amountIn * swapRate) / 100;
        require(amountOut >= params.amountOutMinimum, "MockRouter: Insufficient output");

        IERC20(params.tokenIn).transferFrom(msg.sender, address(this), params.amountIn);
        IERC20(params.tokenOut).transfer(params.recipient, amountOut);

        return amountOut;
    }
}
