// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

/**
 * @title MockSystemContract
 * @notice Test double etched over the real system contract address
 *         (0x8888...8888) so GoalWatcher can be unit-tested locally.
 *         Records subscriptions and callback requests for assertions.
 */
contract MockSystemContract {
    uint256 public subscribeCalls;
    uint256 public callbackRequests;
    uint256 public lastCallbackChainId;
    address public lastCallbackRecipient;
    uint64 public lastCallbackGasLimit;
    bytes public lastCallbackPayload;

    function subscribe(uint256, address, uint256, uint256, uint256, uint256) external {
        subscribeCalls += 1;
    }

    function unsubscribe(uint256, address, uint256, uint256, uint256, uint256) external { }

    function requestCallback(ISystemContract.CallbackVersion, bytes memory config_) external {
        ISystemContract.CallbackConfiguration_V_1_0 memory config =
            abi.decode(config_, (ISystemContract.CallbackConfiguration_V_1_0));
        _record(config);
    }

    function requestCallbackV_1_0(ISystemContract.CallbackConfiguration_V_1_0 memory config_) external {
        _record(config_);
    }

    function _record(ISystemContract.CallbackConfiguration_V_1_0 memory config_) internal {
        callbackRequests += 1;
        lastCallbackChainId = config_.chainId;
        lastCallbackRecipient = config_.recipient;
        lastCallbackGasLimit = config_.gasLimit;
        lastCallbackPayload = config_.payload;
    }

    function debt(address) external pure returns (uint256) {
        return 0;
    }

    receive() external payable { }
}
