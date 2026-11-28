// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { GoalVault } from "../src/GoalVault.sol";

contract GoalVaultTest is Test {
    address payable internal proxy = payable(makeAddr("callbackProxy"));
    address internal watcher = makeAddr("goalWatcher");
    address internal beneficiary = makeAddr("beneficiary");
    address internal alice = makeAddr("alice");

    GoalVault internal vault;

    function setUp() public {
        vault = new GoalVault{ value: 0.01 ether }(IPayable(proxy), watcher, beneficiary);
        vm.deal(alice, 1 ether);
    }

    function test_DepositAccumulatesAndCounts() public {
        vm.prank(alice);
        vault.deposit{ value: 0.001 ether }();
        vm.prank(alice);
        vault.deposit{ value: 0.0015 ether }();
        assertEq(vault.totalSaved(), 0.0025 ether);
        assertEq(vault.depositCount(), 2);
        assertFalse(vault.swept());
    }

    function test_SweepViaProxySendsSavingsKeepsFloat() public {
        vm.prank(alice);
        vault.deposit{ value: 0.002 ether }();
        uint256 before = beneficiary.balance;
        vm.prank(proxy);
        vault.sweep(watcher);
        assertTrue(vault.swept());
        assertEq(vault.sweptAmount(), 0.002 ether);
        assertEq(vault.totalSaved(), 0);
        assertEq(beneficiary.balance - before, 0.002 ether);
        // Operational float stays behind to pay callback charges.
        assertEq(address(vault).balance, 0.01 ether);
    }

    function test_SweepRevertsForDirectCaller() public {
        vm.prank(alice);
        vault.deposit{ value: 0.001 ether }();
        vm.prank(alice);
        vm.expectRevert();
        vault.sweep(watcher);
    }

    function test_SweepRevertsForWrongReactiveSender() public {
        vm.prank(alice);
        vault.deposit{ value: 0.001 ether }();
        vm.prank(proxy);
        vm.expectRevert();
        vault.sweep(alice); // proxy delivers, but not for our watcher
    }

    function test_DepositAfterSweepReverts() public {
        vm.prank(alice);
        vault.deposit{ value: 0.001 ether }();
        vm.prank(proxy);
        vault.sweep(watcher);
        vm.prank(alice);
        vm.expectRevert();
        vault.deposit{ value: 0.001 ether }();
    }
}
