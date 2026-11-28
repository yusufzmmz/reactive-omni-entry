// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { GoalWatcher } from "../src/GoalWatcher.sol";
import { MockSystemContract } from "./MockSystemContract.sol";

contract GoalWatcherTest is Test {
    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    uint256 internal constant BASE_SEPOLIA = 84532;

    address internal vault = makeAddr("goalVault");
    address internal depositor = makeAddr("depositor");

    GoalWatcher internal watcher;

    function setUp() public {
        MockSystemContract mock = new MockSystemContract();
        vm.etch(SYSTEM_ADDR, address(mock).code);
        watcher = new GoalWatcher{ value: 1 ether }();
        watcher.configure(BASE_SEPOLIA, vault, 0.002 ether);
    }

    function _system() internal view returns (MockSystemContract) {
        return MockSystemContract(payable(SYSTEM_ADDR));
    }

    function _depositLog(uint256 amount, uint256 totalAfter) internal view returns (IReactive.LogRecord memory) {
        return IReactive.LogRecord({
            chainId: BASE_SEPOLIA,
            contractAddress: vault,
            topic0: watcher.DEPOSITED_TOPIC0(),
            topic1: uint256(uint160(depositor)),
            topic2: 0,
            topic3: 0,
            data: abi.encode(amount, totalAfter),
            blockNumber: 1,
            opCode: 3,
            blockHash: 0,
            txHash: 0,
            logIndex: 0
        });
    }

    function test_BelowGoalDepositObservedNoTrigger() public {
        IReactive.LogRecord memory log_ = _depositLog(0.001 ether, 0.001 ether);
        vm.prank(SYSTEM_ADDR);
        watcher.react(log_);
        assertEq(watcher.eventsSeen(), 1);
        assertEq(watcher.lastSeenTotal(), 0.001 ether);
        assertFalse(watcher.goalTriggered());
    }

    function test_CrossingGoalTriggersOnce() public {
        IReactive.LogRecord memory log1 = _depositLog(0.001 ether, 0.001 ether);
        IReactive.LogRecord memory log2 = _depositLog(0.0015 ether, 0.0025 ether);
        IReactive.LogRecord memory log3 = _depositLog(0.001 ether, 0.0035 ether);
        vm.prank(SYSTEM_ADDR);
        watcher.react(log1);
        vm.prank(SYSTEM_ADDR);
        watcher.react(log2);
        assertTrue(watcher.goalTriggered());
        // Exactly one callback requested: to the vault, on Base Sepolia,
        // carrying the sweep(address) payload with the placeholder sender.
        assertEq(_system().callbackRequests(), 1);
        assertEq(_system().lastCallbackChainId(), BASE_SEPOLIA);
        assertEq(_system().lastCallbackRecipient(), vault);
        assertEq(
            _system().lastCallbackPayload(), abi.encodeWithSignature("sweep(address)", address(0))
        );
        assertEq(watcher.eventsSeen(), 2);
        // Further deposits are still observed but never re-trigger.
        vm.prank(SYSTEM_ADDR);
        watcher.react(log3);
        assertEq(watcher.eventsSeen(), 3);
        assertTrue(watcher.goalTriggered());
    }

    function test_ReactRevertsForNonSystem() public {
        IReactive.LogRecord memory log_ = _depositLog(0.001 ether, 0.001 ether);
        vm.prank(depositor);
        vm.expectRevert();
        watcher.react(log_);
    }

    function test_IgnoresForeignContractLogs() public {
        IReactive.LogRecord memory log_ = _depositLog(5 ether, 5 ether);
        log_.contractAddress = makeAddr("someOtherContract");
        vm.prank(SYSTEM_ADDR);
        watcher.react(log_);
        assertEq(watcher.eventsSeen(), 0);
        assertFalse(watcher.goalTriggered());
    }
}
