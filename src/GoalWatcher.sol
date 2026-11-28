// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { AbstractReactive } from "@reactive/src/base/AbstractReactive.sol";

/**
 * @title GoalWatcher — the reactive half of "set a savings goal and forget it"
 * @notice Deployed on Reactive Lasna. Subscribes to `Deposited` events of a
 *         GoalVault on an origin chain (Base Sepolia in the demo). Every
 *         deposit is observed and mirrored here; the moment the cumulative
 *         total reaches the configured goal, the watcher requests a callback
 *         that makes the vault sweep the savings to its beneficiary —
 *         fully on-chain, no bot, no keeper, nobody has to press a button.
 */
contract GoalWatcher is AbstractReactive {
    /// @notice topic0 of GoalVault's `Deposited(address,uint256,uint256)` event.
    uint256 public constant DEPOSITED_TOPIC0 = uint256(keccak256("Deposited(address,uint256,uint256)"));

    /// @notice Gas limit forwarded to the destination-chain callback call.
    uint64 private constant CALLBACK_GAS_LIMIT = 1000000;

    /// @notice Account that deployed the watcher and may configure it.
    address public immutable owner;

    /// @notice Origin chain the vault lives on (also the destination chain).
    uint256 public originChainId;

    /// @notice The GoalVault being watched (origin contract and callback recipient).
    address public vault;

    /// @notice Savings goal in wei. Reaching it triggers the sweep callback.
    uint256 public goalAmount;

    /// @notice Cumulative saved total from the most recent observed deposit.
    uint256 public lastSeenTotal;

    /// @notice How many deposits have been observed.
    uint256 public eventsSeen;

    /// @notice Whether `configure()` has run (subscription is live).
    bool public configured;

    /// @notice Whether the goal has fired (guards against double sweeps).
    bool public goalTriggered;

    /// @notice Emitted for every observed deposit.
    event DepositObserved(address indexed from, uint256 amount, uint256 totalAfter);

    /// @notice Emitted when the goal is reached and the callback is requested.
    event GoalReached(uint256 totalSaved, uint256 goal);

    constructor() payable {
        owner = msg.sender;
    }

    modifier onlyOwner() {
        require(msg.sender == owner, "GoalWatcher: not owner");
        _;
    }

    /// @notice Point the watcher at a GoalVault and start the subscription.
    /// @param originChainId_ Chain the vault is deployed on (84532 = Base Sepolia).
    /// @param vault_ The GoalVault contract address.
    /// @param goalAmount_ Savings goal in wei.
    function configure(uint256 originChainId_, address vault_, uint256 goalAmount_) external onlyOwner {
        require(!configured, "GoalWatcher: already configured");
        require(vault_ != address(0), "GoalWatcher: zero vault");
        require(goalAmount_ > 0, "GoalWatcher: zero goal");
        originChainId = originChainId_;
        vault = vault_;
        goalAmount = goalAmount_;
        configured = true;
        SYSTEM.subscribe(
            originChainId_, vault_, DEPOSITED_TOPIC0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );
    }

    /// @inheritdoc IReactive
    function react(LogRecord memory log_) external onlySystem {
        if (!configured || log_.contractAddress != vault || log_.topic0 != DEPOSITED_TOPIC0) {
            return;
        }
        (uint256 amount, uint256 totalAfter) = abi.decode(log_.data, (uint256, uint256));
        address from = address(uint160(log_.topic1));
        eventsSeen += 1;
        lastSeenTotal = totalAfter;
        emit DepositObserved(from, amount, totalAfter);

        if (!goalTriggered && totalAfter >= goalAmount) {
            goalTriggered = true;
            emit GoalReached(totalAfter, goalAmount);
            bytes memory payload = abi.encodeWithSignature("sweep(address)", address(0));
            SYSTEM.requestCallbackV_1_0(
                ISystemContract.CallbackConfiguration_V_1_0({
                    chainId: originChainId,
                    recipient: vault,
                    gasLimit: CALLBACK_GAS_LIMIT,
                    payload: payload
                })
            );
        }
    }

    /// @notice Settles any outstanding debt from this contract's own balance.
    function coverDebt() external {
        _coverDebt();
    }
}
