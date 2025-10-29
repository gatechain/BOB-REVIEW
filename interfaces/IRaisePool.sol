// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

interface IRaisePool {
    enum RaiseStatus {
        NotStarted,
        Raising,
        Finished,
        Paused,
        Claimable
    }

    function raise(uint256 _amount, uint256 _expireTime, bytes calldata _signature) external payable;

    function claim() external;

    function refund() external;

    function getRaiseStatus() external view returns (RaiseStatus);
}
