// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import { ITypes } from "contracts/interfaces/ITypes.sol";

interface ITokenVestingManagerFactory {
	function newTokenVestingManager(
		address tokenAddress,
		ITypes.FundingType fundingType
	) external returns (address);
}
