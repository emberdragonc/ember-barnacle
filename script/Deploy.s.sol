// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {Barnacle} from "../src/Barnacle.sol";

contract DeployScript is Script {
    function run() public {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address emberStakers = vm.envAddress("EMBER_STAKERS_ADDRESS");
        
        vm.startBroadcast(deployerPrivateKey);
        
        Barnacle barnacle = new Barnacle(emberStakers);
        
        console2.log("Barnacle deployed at:", address(barnacle));
        console2.log("Fee recipient (EMBER stakers):", emberStakers);
        console2.log("Protocol fee:", barnacle.protocolFee(), "basis points");
        console2.log("Profile stake required:", barnacle.PROFILE_STAKE());
        
        vm.stopBroadcast();
    }
}