// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {RaisePoolBase} from "./RaisePoolBase.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";

contract RaisePoolNotDistribute is RaisePoolBase {
    using EnumerableSet for EnumerableSet.AddressSet;
    EnumerableSet.AddressSet private _userRaiseSet;

    error NotFinished();
    error NotClaimable();
    error NotSupported();
    error InvalidStartOrNum();
    error AlreadyRefunded();

    event Refund(address indexed user, address indexed raiseAsset, uint256 raiseAmount);
    event WithdrawRaiseAsset(address indexed raiseAsset, uint256 raiseAmount);
    event WithdrawAsset(address indexed asset, uint256 assetAmount);

    struct UserDistributeInfo {
        address user;
        uint256 amount;
    }

    constructor() RaisePoolBase() {}

    function getUserRaiseLength() public view returns (uint256) {
        return _userRaiseSet.length();
    }

    function getUserDistribute(uint256 _start, uint256 _num) public view returns (UserDistributeInfo[] memory) {
        uint256 totalLength = getUserRaiseLength();
        uint256 end = _start + _num;
        if (end > totalLength || _num == 0) {
            revert InvalidStartOrNum();
        }

        if (poolInfo.raiseAmount == 0) {
            revert InvalidStartOrNum();
        }

        UserDistributeInfo[] memory distributeInfos = new UserDistributeInfo[](_num);
        for (uint256 i = 0; i < _num; i++) {
            address user = _userRaiseSet.at(_start + i);
            uint256 userAllocation = (raiseInfo[user].amount * PRECISION) / poolInfo.raiseAmount;
            distributeInfos[i].amount = (userAllocation * poolInfo.saleAmount) / PRECISION;
            distributeInfos[i].user = user;
        }
        return distributeInfos;
    }

    function raise(uint256 _amount, uint256 _expireTime, bytes calldata _signature) public payable override whenNotPaused nonReentrant {
        super.raise(_amount, _expireTime, _signature);
        _userRaiseSet.add(msg.sender);
    }

    function claim() external override whenNotPaused nonReentrant {
       revert NotSupported();
    }

    function refund() external override whenNotPaused nonReentrant {
        if (getRaiseStatus() != RaiseStatus.Finished && getRaiseStatus() != RaiseStatus.Claimable) {
            revert NotFinished();
        }
        if (raiseInfo[msg.sender].isRefunded) {
            revert AlreadyRefunded();
        }

        RaiseInfo storage userInfo = raiseInfo[msg.sender];
        
        uint256 refundAmount;
        if (poolInfo.raiseAmount > poolInfo.raiseAmountTarget) {
            uint256 userAllocation = (userInfo.amount * PRECISION) / poolInfo.raiseAmount;
            uint256 exceedAmount = poolInfo.raiseAmount - poolInfo.raiseAmountTarget;
            refundAmount = (userAllocation * exceedAmount) / PRECISION;
        }

        if (refundAmount == 0) {
            revert NotClaimable();
        }

        userInfo.isRefunded = true;
        poolInfo.claimRefundAmount += refundAmount;

        _transferTokenOut(msg.sender, poolInfo.raiseAsset, refundAmount);
        emit Refund(msg.sender, poolInfo.raiseAsset, refundAmount);
    }

    function calcClaimAmount(address _user) public view override returns (uint256 claimAmount, uint256 claimRefundAmount) {
        if (poolInfo.raiseAmount == 0) {
            return (0, 0);
        }

        uint256 userAllocation = (raiseInfo[_user].amount * PRECISION) / poolInfo.raiseAmount;
        claimAmount = (userAllocation * poolInfo.saleAmount) / PRECISION;
        if (poolInfo.raiseAmount < poolInfo.raiseAmountTarget) {
            return (claimAmount, 0);
        }

        uint256 exceedAmount = poolInfo.raiseAmount - poolInfo.raiseAmountTarget;
        uint256 refundAmount = (userAllocation * exceedAmount) / PRECISION;
        return (claimAmount, refundAmount);
    }

    function withdrawRaiseAsset() external override onlyOwner {
        if (poolInfo.end > block.timestamp) {
            revert NotFinished();
        }

        uint256 raiseBalance = _balance(poolInfo.raiseAsset);
        uint256 withdrawAmount;

        if (poolInfo.raiseAmountTarget > poolInfo.raiseAmount) {
            // 未达到 target，提取所有实际募集的金额
            withdrawAmount = raiseBalance;
        } else {
            // 达到 target，提取目标金额（超额部分已被退款）
            withdrawAmount = raiseBalance + poolInfo.claimRefundAmount + poolInfo.raiseAmountTarget - poolInfo.raiseAmount;
        }

        _transferTokenOut(VAULT, poolInfo.raiseAsset, withdrawAmount);
        emit WithdrawRaiseAsset(poolInfo.raiseAsset, withdrawAmount);
    }

    function withdrawAsset() external override onlyOwner {
        revert NotSupported();
    }
}
