// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {TipJarV2} from "../src/TipJarV2.sol";
import {MockUSDC} from "../src/MockUSDC.sol";

contract Deploy is Script {
    function run() external {
        vm.startBroadcast();

        TipJarV2 jar = new TipJarV2(0.0001 ether); // min ETH tip
        MockUSDC usdc = new MockUSDC();
        jar.setAllowedToken(address(usdc), true);

        vm.stopBroadcast();

        console.log("TipJarV2:", address(jar));
        console.log("MockUSDC:", address(usdc));
    }
}
