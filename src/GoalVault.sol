// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { AbstractCallback } from "@reactive/src/base/AbstractCallback.sol";

/**
 * @title GoalVault — "set a savings goal and forget it"
 * @notice Lives on the destination chain (Base Sepolia in the demo deployment).
 *         Anyone (in practice: the owner) deposits ETH with `deposit()`. Every
 *         deposit emits `Deposited`, which a reactive contract on Reactive
 *         Lasna watches. When cumulative deposits reach the goal configured
 *         on the watcher, the watcher requests a callback and this vault
 *         automatically sweeps the saved amount to the beneficiary — no
 *         further transaction from the user is ever needed.
 * @dev    The vault also receives Reactive callbacks, so it inherits
 *         AbstractCallback: `sweep()` can only be invoked by the chain's
 *         callback proxy, and only on behalf of the authorized reactive
 *         contract. The contract keeps a small operational float (funded at
 *         deployment) to pay callback charges billed by the proxy; only the
 *         tracked savings (`totalSaved`) are swept.
 */
contract GoalVault is AbstractCallback {
    /// @notice Recipient of the swept savings once the goal is reached.
    address public immutable beneficiary;

    /// @notice Account that deployed the vault.
    address public immutable owner;

    /// @notice Sum of all deposits not yet swept (the user's savings).
    uint256 public totalSaved;

    /// @notice Number of deposits received.
    uint256 public depositCount;

    /// @notice Whether the goal has been reached and the savings swept.
    bool public swept;

    /// @notice Amount that was swept to the beneficiary.
    uint256 public sweptAmount;

    /// @notice Emitted on every deposit. This is the origin event the
    ///         reactive contract subscribes to.
    /// @param from The depositor.
    /// @param amount Deposit amount in wei.
    /// @param totalAfter Cumulative saved amount after this deposit.
    event Deposited(address indexed from, uint256 amount, uint256 totalAfter);

    /// @notice Emitted when the goal is reached and savings are swept.
    /// @param reactive The reactive contract that requested the callback.
    /// @param beneficiary_ Recipient of the swept funds.
    /// @param amount Amount swept in wei.
    event GoalSwept(address indexed reactive, address indexed beneficiary_, uint256 amount);

    /// @param callbackProxy_ Callback proxy of this chain (bills this contract for callbacks).
    /// @param callbackSender_ The reactive contract (GoalWatcher on Lasna) authorized to trigger `sweep()`.
    /// @param beneficiary_ Recipient of the swept savings.
    constructor(IPayable callbackProxy_, address callbackSender_, address beneficiary_)
        payable
        AbstractCallback(callbackProxy_, callbackSender_)
    {
        beneficiary = beneficiary_;
        owner = msg.sender;
    }

    /// @notice Deposit ETH toward the savings goal. Emits `Deposited`, which
    ///         is the event the reactive contract reacts to.
    function deposit() external payable {
        require(!swept, "GoalVault: goal already swept");
        require(msg.value > 0, "GoalVault: zero deposit");
        totalSaved += msg.value;
        depositCount += 1;
        emit Deposited(msg.sender, msg.value, totalSaved);
    }

    /// @notice Sweep the saved amount to the beneficiary. Callable only by
    ///         the callback proxy, and only for the authorized reactive
    ///         contract (its address is injected as the first argument by
    ///         the proxy and checked by `onlyCallbackSender`).
    /// @param reactive_ Injected address of the requesting reactive contract.
    function sweep(address reactive_) external onlyServiceProvider onlyCallbackSender(reactive_) {
        require(!swept, "GoalVault: already swept");
        uint256 amount = totalSaved;
        require(amount > 0, "GoalVault: nothing saved");
        swept = true;
        sweptAmount = amount;
        totalSaved = 0;
        (bool success,) = payable(beneficiary).call{ value: amount }("");
        require(success, "GoalVault: sweep transfer failed");
        emit GoalSwept(reactive_, beneficiary, amount);
    }

    /// @notice Settles any outstanding callback debt from this contract's
    ///         own balance (the operational float).
    function coverDebt() external {
        _coverDebt();
    }
}
