// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.13;

import {Script} from "forge-std/Script.sol";
import {YapHouse} from "../src/YapHouse.sol";

contract CounterScript is Script {
    YapHouse public counter;

    function setUp() public {}

    function run() public {
        vm.startBroadcast();

        counter = new YapHouse();

        vm.stopBroadcast();
    }
}
