// SPDX-License-Identifier: MIT
pragma solidity ^0.8.31;

import {Script, console} from "forge-std/Script.sol";
import {StoreEscrowFactory} from "../src/StoreEscrowFactory.sol";

/// @notice Deploy the factory to Base. Requires USDC, OPERATOR, PLATFORM_TREASURY, OWNER env addresses.
contract DeployFactory is Script {
    address constant BASE_USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;

    function run() external {
        address usdc = vm.envOr("USDC", BASE_USDC);
        address operator = vm.envAddress("OPERATOR");
        address treasury = vm.envAddress("PLATFORM_TREASURY");
        address owner = vm.envAddress("OWNER");

        vm.startBroadcast();
        StoreEscrowFactory factory = new StoreEscrowFactory(usdc, operator, treasury, owner);
        vm.stopBroadcast();

        console.log("StoreEscrowFactory", address(factory));
        console.log("implementation", factory.implementation());
    }
}
