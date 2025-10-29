// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import { ITokenVestingManagerFactory } from "contracts/interfaces/ITokenVestingManagerFactory.sol";
import { ITokenVestingManager } from "contracts/interfaces/ITokenVestingManager.sol";
import { ITypes } from "contracts/interfaces/ITypes.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract TokenVestingManagerTool is Ownable {
	ITokenVestingManagerFactory public immutable factory;

	uint256 private vestingIdNonce;

	struct userVestingInfo {
		bytes32 vestingId;
		address recipient;
	}

	mapping(address => userVestingInfo) public userAddressToVestingInfos;

	ITokenVestingManager[] public createdManagers;

	mapping(address => ITokenVestingManager) public managerByCreator;

	event ManagerCreated(
		address indexed creator,
		address indexed token,
		address indexed manager,
		ITypes.FundingType fundingType
	);

	event VestingCreated(
		address indexed recipient,
		bytes32 indexed vestingId
	);

	error InvalidFactoryAddress();
	error AdminAccessRequired();
	error VestingNotFound();

	constructor(address factoryAddress_) Ownable(msg.sender) {
		if (factoryAddress_ == address(0)) revert InvalidFactoryAddress();
		factory = ITokenVestingManagerFactory(factoryAddress_);
	}

	function createManager(
		address tokenAddress,
		ITypes.FundingType fundingType
	) external onlyOwner returns (ITokenVestingManager) {
		address newManager = factory.newTokenVestingManager(
			tokenAddress,
			fundingType
		);

		createdManagers.push(ITokenVestingManager(newManager));
		managerByCreator[msg.sender] = ITokenVestingManager(newManager);
		emit ManagerCreated(msg.sender, tokenAddress, address(newManager), fundingType);

		IERC20(tokenAddress).approve(address(newManager), type(uint256).max);

		return ITokenVestingManager(newManager);
	}

	function createVesting(
		address recipient,
		uint32 startTimestamp,
		uint32 endTimestamp,
		uint32 timelock,
		uint256 initialUnlock,
		uint32 cliffReleaseTimestamp,
		uint256 cliffAmount,
		uint32 releaseIntervalSecs,
		uint256 linearVestAmount,
		bool isRevocable
	) external onlyOwner {
		managerByCreator[msg.sender].createVesting(recipient, startTimestamp, endTimestamp, timelock, initialUnlock, cliffReleaseTimestamp, cliffAmount, releaseIntervalSecs, linearVestAmount, isRevocable);
		bytes32 vestingId = bytes32(vestingIdNonce++);
		userAddressToVestingInfos[recipient] = userVestingInfo(vestingId, recipient);
		emit VestingCreated(recipient, vestingId);
	}

	function createVestingBatch(
		address[] memory recipients,
		uint32[] memory startTimestamps,
		uint32[] memory endTimestamps,
		uint32[] memory timelocks,
		uint256[] memory initialUnlocks,
		uint32[] memory cliffReleaseTimestamps,
		uint256[] memory cliffAmounts,
		uint32[] memory releaseIntervalSecs,
		uint256[] memory linearVestAmounts,
		bool[] memory isRevocables
	) external onlyOwner {
		managerByCreator[msg.sender].createVestingBatch(ITokenVestingManager.CreateVestingBatchParams({
			_recipients: recipients,
			_startTimestamps: startTimestamps,	
			_endTimestamps: endTimestamps,
			_timelocks: timelocks,
			_initialUnlocks: initialUnlocks,
			_cliffReleaseTimestamps: cliffReleaseTimestamps,
			_cliffAmounts: cliffAmounts,
			_releaseIntervalSecs: releaseIntervalSecs,
			_linearVestAmounts: linearVestAmounts,
			_isRevocables: isRevocables
		}));
		for(uint256 i = 0; i < recipients.length; i++){
			bytes32 vestingId = bytes32(vestingIdNonce++);
			userAddressToVestingInfos[recipients[i]] = userVestingInfo(vestingId, recipients[i]);
			emit VestingCreated(recipients[i], vestingId);
		}
	}

	function claim() external payable{
		if(userAddressToVestingInfos[msg.sender].recipient == address(0)) revert VestingNotFound();
		managerByCreator[owner()].adminClaim(userAddressToVestingInfos[msg.sender].vestingId);
	}

	function getUserVestingInfo(address user) external view returns (uint256, uint256, uint256) {
		if (userAddressToVestingInfos[user].recipient == address(0)) revert VestingNotFound();
		bytes32 vestingId = userAddressToVestingInfos[user].vestingId;
		return (managerByCreator[owner()].getClaimableAmount(vestingId),
		 	managerByCreator[owner()].getVestingInfo(vestingId).claimedAmount,
			managerByCreator[owner()].getVestingInfo(vestingId).initialUnlock + 
			managerByCreator[owner()].getVestingInfo(vestingId).cliffAmount + 
			managerByCreator[owner()].getVestingInfo(vestingId).linearVestAmount
		);
	}
	
	function getCreatedManagersCount() external view returns (uint256) {
		return createdManagers.length;
	}

	function getAllCreatedManagers()
		external
		view
		returns (ITokenVestingManager[] memory)
	{
		return createdManagers;
	}

}
