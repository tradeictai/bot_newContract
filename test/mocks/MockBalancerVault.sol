// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "../../src/Interfaces.sol";

/**
 * @title MockBalancerVault
 * @notice Mock implementation of Balancer V2 Vault for testing
 * @dev Balancer V2 flash loans have 0% fees
 */
contract MockBalancerVault is IVault {
    bool public shouldFail;
    uint256 public flashLoanFeePercentage = 0; // Balancer V2 has 0% fees

    function setShouldFail(bool _shouldFail) external {
        shouldFail = _shouldFail;
    }

    function setFlashLoanFeePercentage(uint256 _feePercentage) external {
        flashLoanFeePercentage = _feePercentage;
    }

    function flashLoan(
        IFlashLoanRecipient recipient,
        IERC20[] memory tokens,
        uint256[] memory amounts,
        bytes memory userData
    ) external override {
        require(!shouldFail, "MockBalancerVault: Flash loan failed");
        require(tokens.length == amounts.length, "MockBalancerVault: Array length mismatch");

        uint256[] memory feeAmounts = new uint256[](tokens.length);

        // Transfer tokens to recipient
        for (uint256 i = 0; i < tokens.length; i++) {
            // Calculate fee (0% by default for Balancer V2)
            feeAmounts[i] = (amounts[i] * flashLoanFeePercentage) / 10000;

            // Transfer loan amount to recipient
            tokens[i].transfer(address(recipient), amounts[i]);
        }

        // Call recipient's callback
        recipient.receiveFlashLoan(tokens, amounts, feeAmounts, userData);

        // Collect repayment + fees
        // Note: The recipient should have transferred the tokens back to us during the callback
        // We just verify the balance increased correctly
        for (uint256 i = 0; i < tokens.length; i++) {
            uint256 amountToRepay = amounts[i] + feeAmounts[i];
            // In the real Balancer vault, tokens are pulled back
            // But our mock receives them via transfer in the callback, so we just verify
            require(
                tokens[i].balanceOf(address(this)) >= amountToRepay,
                "MockBalancerVault: Insufficient repayment"
            );
        }
    }
}
