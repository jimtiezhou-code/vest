// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {Vesting} from "../src/Vesting.sol";
import {MockERC20} from "../src/MockERC20.sol";

/// @title DeployVesting
/// @notice Deployment script for the Vesting contract.
/// @dev Run with:
///      forge script script/Deploy.s.sol:DeployVesting --rpc-url <RPC_URL> --broadcast
contract DeployVesting is Script {
    function run() external {
        // -------- Configuration --------
        address beneficiary = vm.envAddress("BENEFICIARY");
        address tokenAddress = vm.envAddress("TOKEN_ADDRESS");
        uint256 totalAllocation = vm.envUint("TOTAL_ALLOCATION");

        vm.startBroadcast();

        Vesting vesting = new Vesting(
            MockERC20(tokenAddress),
            beneficiary,
            totalAllocation
        );

        vm.stopBroadcast();

        console2.log("Vesting contract deployed at:", address(vesting));
        console2.log("Beneficiary:", beneficiary);
        console2.log("Token:", tokenAddress);
        console2.log("Total Allocation:", totalAllocation);
        console2.log("Start timestamp:", vesting.start());
        console2.log("Cliff Duration:", vesting.CLIFF_DURATION(), "seconds (12 months)");
        console2.log("Vesting Duration:", vesting.VESTING_DURATION(), "seconds (24 months)");
    }
}
