// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {Vesting} from "../src/Vesting.sol";
import {MockERC20} from "../src/MockERC20.sol";

/// @title VestingTest
/// @notice Comprehensive tests for the Vesting contract using Foundry's time simulation.
contract VestingTest is Test {
    Vesting public vesting;
    MockERC20 public token;

    address public beneficiary = makeAddr("beneficiary");
    address public owner = makeAddr("owner");
    address public stranger = makeAddr("stranger");

    uint256 public constant TOTAL_ALLOCATION = 1_000_000 * 1e18; // 1 million tokens
    uint256 public constant MONTH = 30 days;

    // Events
    event ERC20Released(address indexed token, uint256 amount);

    function setUp() public {
        // Deploy mock ERC20 token
        token = new MockERC20("Test Token", "TST", 18);

        // Mint 1 million tokens to the owner
        token.mint(owner, TOTAL_ALLOCATION);
    }

    /// @dev Helper to deploy the vesting contract and transfer tokens to it.
    function _deployAndFund() internal {
        vm.prank(owner);
        vesting = new Vesting(token, beneficiary, TOTAL_ALLOCATION);

        // Transfer tokens to the vesting contract
        vm.prank(owner);
        bool success = token.transfer(address(vesting), TOTAL_ALLOCATION);
        assertTrue(success, "token transfer failed");
    }

    // ==================== Constructor Tests ====================

    function test_Constructor_SetsCorrectParameters() public {
        uint256 deployTime = block.timestamp;

        vm.prank(owner);
        vesting = new Vesting(token, beneficiary, TOTAL_ALLOCATION);

        assertEq(address(vesting.token()), address(token), "token mismatch");
        assertEq(vesting.beneficiary(), beneficiary, "beneficiary mismatch");
        assertEq(vesting.start(), deployTime, "start time mismatch");
        assertEq(vesting.totalAllocation(), TOTAL_ALLOCATION, "total allocation mismatch");
        assertEq(vesting.released(), 0, "released should be 0");
        assertEq(vesting.owner(), owner, "owner mismatch");
    }

    function test_Constructor_RevertsZeroToken() public {
        vm.prank(owner);
        vm.expectRevert(Vesting.InvalidToken.selector);
        new Vesting(MockERC20(address(0)), beneficiary, TOTAL_ALLOCATION);
    }

    function test_Constructor_RevertsZeroBeneficiary() public {
        vm.prank(owner);
        vm.expectRevert(Vesting.InvalidBeneficiary.selector);
        new Vesting(token, address(0), TOTAL_ALLOCATION);
    }

    // ==================== Cliff Period Tests ====================

    function test_VestedAmount_DuringCliff_ReturnsZero() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // At start (month 0): 0
        assertEq(vesting.vestedAmount(), 0, "month 0 should be 0");

        // Month 6: still in cliff, should be 0
        vm.warp(start + 6 * MONTH);
        assertEq(vesting.vestedAmount(), 0, "month 6 should be 0");

        // Month 11: still in cliff, should be 0
        vm.warp(start + 11 * MONTH);
        assertEq(vesting.vestedAmount(), 0, "month 11 should be 0");

        // Exactly at cliff end (12 months): should still be 0 (boundary)
        vm.warp(start + 12 * MONTH);
        assertEq(vesting.vestedAmount(), 0, "cliff end should be 0");
    }

    function test_Releasable_DuringCliff_ReturnsZero() public {
        _deployAndFund();
        uint256 start = vesting.start();

        vm.warp(start + 6 * MONTH);
        assertEq(vesting.releasable(), 0, "releasable during cliff should be 0");
    }

    function test_Release_DuringCliff_Reverts() public {
        _deployAndFund();
        uint256 start = vesting.start();

        vm.warp(start + 6 * MONTH);
        vm.expectRevert(Vesting.NoTokensToRelease.selector);
        vesting.release();
    }

    // ==================== Linear Vesting Tests ====================

    function test_VestedAmount_Month13_OneTwentyFourth() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Month 13: 1 month after cliff = 1/24 vested
        vm.warp(start + 13 * MONTH);
        uint256 expected = TOTAL_ALLOCATION / 24;
        assertEq(vesting.vestedAmount(), expected, "month 13 should be 1/24");
    }

    function test_VestedAmount_Month14_TwoTwentyFourths() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Month 14: 2/24 vested
        vm.warp(start + 14 * MONTH);
        uint256 expected = (TOTAL_ALLOCATION * 2) / 24;
        assertEq(vesting.vestedAmount(), expected, "month 14 should be 2/24");
    }

    function test_VestedAmount_Month18_HalfVested() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Month 18: 6 months after cliff = 6/24 = 1/4 vested
        vm.warp(start + 18 * MONTH);
        uint256 expected = TOTAL_ALLOCATION / 4;
        assertEq(vesting.vestedAmount(), expected, "month 18 should be 1/4");
    }

    function test_VestedAmount_Month24_HalfVested() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Month 24: 12 months after cliff = 12/24 = 1/2 vested
        vm.warp(start + 24 * MONTH);
        uint256 expected = TOTAL_ALLOCATION / 2;
        assertEq(vesting.vestedAmount(), expected, "month 24 should be 1/2");
    }

    function test_VestedAmount_Month30_PartialVested() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Month 30: 18 months after cliff = 18/24 = 3/4 vested
        vm.warp(start + 30 * MONTH);
        uint256 expected = (TOTAL_ALLOCATION * 3) / 4;
        assertEq(vesting.vestedAmount(), expected, "month 30 should be 3/4");
    }

    function test_VestedAmount_Month36_FullyVested() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Month 36: fully vested
        vm.warp(start + 36 * MONTH);
        assertEq(vesting.vestedAmount(), TOTAL_ALLOCATION, "month 36 should be fully vested");
    }

    function test_VestedAmount_AfterMonth36_FullyVested() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Well past full vesting
        vm.warp(start + 48 * MONTH);
        assertEq(vesting.vestedAmount(), TOTAL_ALLOCATION, "after full vesting should be 100%");
    }

    function test_VestedAmountAt_SpecificTimestamps() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Test vestedAmountAt with explicit timestamps
        // forge-lint: disable-next-line(unsafe-typecast)
        assertEq(vesting.vestedAmountAt(uint64(start + 13 * MONTH)), TOTAL_ALLOCATION / 24);
        // forge-lint: disable-next-line(unsafe-typecast)
        assertEq(vesting.vestedAmountAt(uint64(start + 24 * MONTH)), TOTAL_ALLOCATION / 2);
        // forge-lint: disable-next-line(unsafe-typecast)
        assertEq(vesting.vestedAmountAt(uint64(start + 36 * MONTH)), TOTAL_ALLOCATION);
    }

    // ==================== Release Tests ====================

    function test_Release_Month13_TransfersOneTwentyFourth() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Warp to month 13
        vm.warp(start + 13 * MONTH);

        uint256 expected = TOTAL_ALLOCATION / 24;
        uint256 beneficiaryBefore = token.balanceOf(beneficiary);
        uint256 vestingBefore = token.balanceOf(address(vesting));

        vm.expectEmit(true, true, true, true);
        emit ERC20Released(address(token), expected);

        vesting.release();

        assertEq(token.balanceOf(beneficiary), beneficiaryBefore + expected, "beneficiary balance");
        assertEq(token.balanceOf(address(vesting)), vestingBefore - expected, "vesting balance");
        assertEq(vesting.released(), expected, "released amount");
        assertEq(vesting.releasable(), 0, "nothing more releasable right now");
    }

    function test_Release_CalledTwiceInSameMonth_SecondCallReverts() public {
        _deployAndFund();
        uint256 start = vesting.start();

        vm.warp(start + 13 * MONTH);
        vesting.release(); // First release succeeds

        // Second release should revert — nothing more to release
        vm.expectRevert(Vesting.NoTokensToRelease.selector);
        vesting.release();
    }

    function test_Release_AccumulatedOverMultipleMonths() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Warp to month 15 (3 months after cliff) without releasing
        vm.warp(start + 15 * MONTH);

        // Should have 3/24 vested
        uint256 expected = (TOTAL_ALLOCATION * 3) / 24;
        assertEq(vesting.releasable(), expected, "3/24 should be releasable");

        vesting.release();

        assertEq(vesting.released(), expected, "released should be 3/24");
        assertEq(token.balanceOf(beneficiary), expected, "beneficiary received 3/24");
        assertEq(vesting.releasable(), 0, "nothing more releasable");
    }

    function test_Release_MultiplePartialReleases() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Release at month 15
        vm.warp(start + 15 * MONTH);
        uint256 firstRelease = vesting.releasable();
        vesting.release();
        assertEq(token.balanceOf(beneficiary), firstRelease);

        // Warp to month 24 and release remaining
        vm.warp(start + 24 * MONTH);
        vesting.release();

        assertEq(vesting.released(), TOTAL_ALLOCATION / 2, "half vested after 24 months");
        assertEq(token.balanceOf(beneficiary), TOTAL_ALLOCATION / 2, "beneficiary has half");
    }

    function test_Release_FullVestingAfterMonth36() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Warp past full vesting
        vm.warp(start + 40 * MONTH);

        uint256 beneficiaryBefore = token.balanceOf(beneficiary);

        vesting.release();

        assertEq(token.balanceOf(beneficiary), beneficiaryBefore + TOTAL_ALLOCATION);
        assertEq(vesting.released(), TOTAL_ALLOCATION);
        assertEq(vesting.releasable(), 0);
        assertEq(token.balanceOf(address(vesting)), 0, "vesting contract should be empty");
    }

    // ==================== Time Simulation Edge Cases ====================

    function test_LinearVesting_IncrementsCorrectlyEachMonth() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // Check each month from 13 to 36
        for (uint256 month = 13; month <= 36; month++) {
            vm.warp(start + month * MONTH);
            uint256 expected = (TOTAL_ALLOCATION * (month - 12)) / 24;
            uint256 actual = vesting.vestedAmount();
            assertEq(actual, expected, string.concat("month ", vm.toString(month), " mismatch"));
        }
    }

    function test_Vesting_PartialMonth_ProportionalVesting() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // At month 13 + 15 days (halfway through month 13 post-cliff)
        // That's 1 month + 15 days after cliff
        vm.warp(start + 13 * MONTH + 15 days);

        // Should be (45 days / 720 days) * TOTAL = (45/720) * TOTAL = TOTAL/16
        // 1.5 months / 24 months = 1.5/24 = 1/16
        uint256 expected = TOTAL_ALLOCATION / 16;
        uint256 actual = vesting.vestedAmount();
        assertEq(actual, expected, "half month should be proportional");
    }

    function test_Vesting_JustBeforeCliffEnd_Zero() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // 1 second before cliff ends
        vm.warp(start + 12 * MONTH - 1);
        assertEq(vesting.vestedAmount(), 0, "1 sec before cliff end should be 0");
    }

    function test_Vesting_JustAfterCliffEnd_Nonzero() public {
        _deployAndFund();
        uint256 start = vesting.start();

        // 1 second after cliff ends — tiny amount vested
        vm.warp(start + 12 * MONTH + 1);

        uint256 vested = vesting.vestedAmount();
        // Should be > 0 but very small
        assertGt(vested, 0, "should have some vested tokens");
        assertLt(vested, TOTAL_ALLOCATION / 24 / 30, "should be less than 1 day of vesting");
    }

    // ==================== Access Control Tests ====================

    function test_Release_CalledByStranger_Succeeds() public {
        // Anyone can call release() to help the beneficiary
        _deployAndFund();
        uint256 start = vesting.start();

        vm.warp(start + 15 * MONTH);
        uint256 expected = (TOTAL_ALLOCATION * 3) / 24;

        vm.prank(stranger);
        vesting.release();

        assertEq(token.balanceOf(beneficiary), expected, "beneficiary should receive tokens");
    }

    // ==================== Constant Tests ====================

    function test_Constants_AreCorrect() public {
        _deployAndFund();
        assertEq(vesting.CLIFF_DURATION(), 360 days, "cliff should be 360 days");
        assertEq(vesting.VESTING_DURATION(), 720 days, "vesting should be 720 days");
    }
}
