// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title Vesting
/// @notice A token vesting contract with a 12-month cliff followed by 24-month linear vesting.
/// @dev After the cliff period (12 months), 1/24 of the total allocation vests each month
///      over the next 24 months. The `release()` function allows the beneficiary to claim
///      their vested tokens at any time.
contract Vesting is Ownable {
    using SafeERC20 for IERC20;

    // ============ Events ============

    /// @notice Emitted when vested tokens are released to the beneficiary.
    /// @param token The ERC20 token address.
    /// @param amount The amount of tokens released.
    event ERC20Released(address indexed token, uint256 amount);

    // ============ Errors ============

    /// @notice Thrown when there are no tokens available to release.
    error NoTokensToRelease();

    /// @notice Thrown when the beneficiary address is zero.
    error InvalidBeneficiary();

    /// @notice Thrown when the token address is zero.
    error InvalidToken();

    // ============ State Variables ============

    /// @notice The ERC20 token being vested.
    IERC20 public immutable token;

    /// @notice The address of the beneficiary receiving the vested tokens.
    address public immutable beneficiary;

    /// @notice The timestamp when the vesting schedule starts (deployment time).
    uint64 public immutable start;

    /// @notice The cliff duration in seconds (12 months = 360 days).
    uint64 public constant CLIFF_DURATION = 360 days;

    /// @notice The linear vesting duration in seconds after the cliff (24 months = 720 days).
    uint64 public constant VESTING_DURATION = 720 days;

    /// @notice The total amount of tokens allocated for vesting.
    uint256 public immutable totalAllocation;

    /// @notice The amount of tokens already released to the beneficiary.
    uint256 public released;

    // ============ Constructor ============

    /// @notice Creates a new Vesting contract.
    /// @param token_ The ERC20 token address to be vested.
    /// @param beneficiary_ The address that will receive the vested tokens.
    /// @param totalAllocation_ The total amount of tokens to be vested.
    /// @dev The vesting start time is set to the block timestamp at deployment.
    ///      The owner should transfer `totalAllocation_` tokens to this contract after deployment.
    constructor(
        IERC20 token_,
        address beneficiary_,
        uint256 totalAllocation_
    ) Ownable(msg.sender) {
        if (address(token_) == address(0)) revert InvalidToken();
        if (beneficiary_ == address(0)) revert InvalidBeneficiary();

        token = token_;
        beneficiary = beneficiary_;
        start = uint64(block.timestamp);
        totalAllocation = totalAllocation_;
    }

    // ============ External Functions ============

    /// @notice Releases vested tokens to the beneficiary.
    /// @dev Only callable when there are tokens available to release. Anyone can call.
    ///      Uses the checks-effects-interactions pattern.
    function release() external {
        uint256 releasable_ = releasable();
        if (releasable_ == 0) revert NoTokensToRelease();

        released += releasable_;

        emit ERC20Released(address(token), releasable_);
        token.safeTransfer(beneficiary, releasable_);
    }

    // ============ Public View Functions ============

    /// @notice Calculates the amount of tokens that have vested up to the current timestamp.
    /// @return The amount of vested tokens.
    function vestedAmount() public view returns (uint256) {
        return _vestedAmount(uint64(block.timestamp));
    }

    /// @notice Calculates the amount of tokens that can be released now.
    /// @return The amount of releasable tokens (vested but not yet released).
    function releasable() public view returns (uint256) {
        return _vestedAmount(uint64(block.timestamp)) - released;
    }

    /// @notice Calculates the amount of tokens that have vested up to a given timestamp.
    /// @param timestamp The timestamp to calculate the vested amount for.
    /// @return The amount of vested tokens at the given timestamp.
    function vestedAmountAt(uint64 timestamp) public view returns (uint256) {
        return _vestedAmount(timestamp);
    }

    // ============ Internal Functions ============

    /// @dev Internal vesting schedule calculation.
    ///      - Before cliff (t < start + CLIFF_DURATION): 0
    ///      - During cliff-to-end of vesting period: linear unlock of 1/24 of total per month
    ///      - After full vesting (t >= start + CLIFF_DURATION + VESTING_DURATION): 100%
    /// @param timestamp The timestamp to calculate the vested amount for.
    /// @return The vested amount.
    function _vestedAmount(uint64 timestamp) internal view returns (uint256) {
        uint64 cliffEnd = start + CLIFF_DURATION;           // 12 months
        uint64 vestingEnd = cliffEnd + VESTING_DURATION;   // 12 + 24 = 36 months

        if (timestamp < cliffEnd) {
            // Still in cliff period — nothing vested
            return 0;
        } else if (timestamp >= vestingEnd) {
            // Fully vested
            return totalAllocation;
        } else {
            // Linear vesting: proportional to time elapsed since cliff end
            // vested = totalAllocation * (timestamp - cliffEnd) / VESTING_DURATION
            return (totalAllocation * (timestamp - cliffEnd)) / VESTING_DURATION;
        }
    }
}
