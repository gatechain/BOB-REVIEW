// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IRaisePool} from "./interfaces/IRaisePool.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Address} from "@openzeppelin/contracts/utils/Address.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

abstract contract RaisePoolBase is IRaisePool, Ownable, Pausable, ReentrancyGuard, EIP712 {
    using SafeERC20 for IERC20;
    using ECDSA for bytes32;

    // ==================== Errors ====================
    error AlreadyInitialized();
    error NotRaising();
    error InvalidAmount();
    error InvalidSignature();
    error LessThanMinAmount();
    error MoreThanMaxAmount();
    error AlreadyStarted();
    error InvalidEndTime();
    error AlreadyFinished();
    error InvalidAddress();
    error InvalidSignerAddress();
    error RecoverWrongTokenCannotBeRaisedAsset();
    error RecoverWrongTokenCannotBeAsset();
    error NotInitialized();

    // ==================== Events ====================
    event Raise(address indexed user, address indexed raiseAsset, uint256 raiseAmount);
    event SetRaisePoolConfig(
        address indexed asset,
        address indexed raiseAsset,
        uint256 raiseAmountTarget,
        uint256 saleAmount,
        uint256 userMinAmount,
        uint256 userMaxAmount,
        uint256 start,
        uint256 end,
        uint256 claimStartTime,
        bool whitelistEnabled
    );
    event SetEndTime(uint256 oldEnd, uint256 newEnd);
    event SetSignerAddress(address indexed oldSignerAddress, address indexed newSignerAddress);
    event RecoverWrongToken(address indexed tokenAddress, uint256 tokenAmount);
    event SetClaimStartTime(uint256 oldClaimStartTime, uint256 newClaimStartTime);

    // ==================== Structs ====================
    struct RaisePoolConfig {
        address asset;
        address raiseAsset;
        uint256 raiseAmountTarget;
        uint256 raiseAmount;
        uint256 saleAmount;
        uint256 claimAmount;
        uint256 claimRefundAmount;
        uint256 userMinAmount;
        uint256 userMaxAmount;
        uint256 start;
        uint256 end;
        uint256 claimStartTime;
        bool whitelistEnabled;
    }

    struct BaseConfig {
        address asset;
        address raiseAsset;
        uint256 raiseAmountTarget;
        uint256 saleAmount;
        uint256 userMinAmount;
        uint256 userMaxAmount;
        uint256 start;
        uint256 end;
        uint256 claimStartTime;
        bool whitelistEnabled;
    }

    struct RaiseInfo {
        uint256 amount;
        bool isClaimed;
        bool isRefunded;
    }

    // ==================== Constants ====================
    uint256 public constant PRECISION = 1e12;
    uint256 public constant BASIS_POINTS = 10000;
    address public constant VAULT = 0x2B8e884535bCaEbBF4751B6677abE5B555045dE0;
    bytes32 public constant RAISE_TYPEHASH = keccak256("Raise(address from,uint256 amount,uint256 expireTime)");

    // ==================== State Variables ====================
    address public signerAddress;
    bool public initialized;
    RaisePoolConfig public poolInfo;
    mapping(address => RaiseInfo) public raiseInfo;

    // ==================== Constructor ====================
    constructor() Ownable(msg.sender) EIP712("RaisePool", "1") {} 

    // ==================== Modifiers ====================
    modifier checkInitialized() {
        if (initialized) {
            revert AlreadyInitialized();
        }
        initialized = true;
        _;
    }

    // ==================== Initialization ====================
    function initialize(address _owner, address _signerAddress, bytes memory _config) public virtual checkInitialized {
        BaseConfig memory config = abi.decode(_config, (BaseConfig));
        if (config.claimStartTime < config.end) {
            revert InvalidEndTime();
        }
        poolInfo = RaisePoolConfig({
            asset: config.asset,
            raiseAsset: config.raiseAsset,
            raiseAmountTarget: config.raiseAmountTarget,
            raiseAmount: 0,
            saleAmount: config.saleAmount,
            claimAmount: 0,
            claimRefundAmount: 0,
            userMinAmount: config.userMinAmount,
            userMaxAmount: config.userMaxAmount,
            start: config.start,
            end: config.end,
            claimStartTime: config.claimStartTime,
            whitelistEnabled: config.whitelistEnabled
        });
        signerAddress = _signerAddress;
        _transferOwnership(_owner);
    }

    // ==================== Core Functions (Abstract - must be implemented by subclasses) ====================
    function claim() external virtual;

    function refund() external virtual;
    
    function calcClaimAmount(address _user) public view virtual returns (uint256 claimAmount, uint256 claimRefundAmount);
    
    function withdrawAsset() external virtual;

    function withdrawRaiseAsset() external virtual;

    // ==================== Raise Function (Shared) ====================
    function raise(
        uint256 _amount,
        uint256 _expireTime,
        bytes calldata _signature
    ) public virtual payable whenNotPaused nonReentrant {
        if (poolInfo.whitelistEnabled) {
            _verifySignature(msg.sender, _amount, _expireTime, _signature);
        }

        RaiseInfo storage userInfo = raiseInfo[msg.sender];

        if (getRaiseStatus() != RaiseStatus.Raising) {
            revert NotRaising();
        }

        if (poolInfo.userMinAmount > _amount) {
            revert LessThanMinAmount();
        }
        if (poolInfo.userMaxAmount < _amount + userInfo.amount) {
            revert MoreThanMaxAmount();
        }

        _transferTokenIn(_amount);

        userInfo.amount += _amount;
        poolInfo.raiseAmount += _amount;

        emit Raise(msg.sender, poolInfo.raiseAsset, _amount);
    }

    // ==================== View Functions ====================
    function getRaiseStatus() public view virtual returns (RaiseStatus) {
        if (paused()) {
            return RaiseStatus.Paused;
        }
        if (block.timestamp < poolInfo.start) {
            return RaiseStatus.NotStarted;
        }
        if (block.timestamp >= poolInfo.start && block.timestamp <= poolInfo.end) {
            return RaiseStatus.Raising;
        }

        if (poolInfo.end < block.timestamp && poolInfo.claimStartTime > block.timestamp) {
            return RaiseStatus.Finished;
        }

        return RaiseStatus.Claimable;
    }

    // ==================== Internal Helper Functions ====================
    function _transferTokenOut(address _to, address _token, uint256 _amount) internal virtual {
        if (_amount == 0) {
            return;
        }
        if (_token == address(0)) {
            Address.sendValue(payable(_to), _amount);
        } else {
            IERC20(_token).safeTransfer(_to, _amount);
        }
    }

    function _transferTokenIn(uint256 _amount) internal virtual {
        if (poolInfo.raiseAsset == address(0)) {
            if (msg.value != _amount) {
                revert InvalidAmount();
            }
        } else {
            if (msg.value > 0) {
                revert InvalidAmount();
            }
            IERC20(poolInfo.raiseAsset).safeTransferFrom(msg.sender, address(this), _amount);
        }
    }

    function _balance(address _token) internal view returns (uint256) {
        if (_token == address(0)) {
            return address(this).balance;
        }
        return IERC20(_token).balanceOf(address(this));
    }

    function _verifySignature(
        address _from,
        uint256 _amount,
        uint256 _expireTime,
        bytes calldata _signature
    ) internal view {
        bytes32 structHash = keccak256(abi.encode(RAISE_TYPEHASH, _from, _amount, _expireTime));
        bytes32 digest = _hashTypedDataV4(structHash);
        address signer = digest.recover(_signature);
        if (signer != signerAddress || block.timestamp > _expireTime) {
            revert InvalidSignature();
        }
    }

    // ==================== Governance Functions ====================
    function pause() external virtual onlyOwner {
        _pause();
    }

    function unpause() external virtual onlyOwner {
        _unpause();
    }

    function setRaisePoolConfig(bytes memory _config) public virtual onlyOwner {
        BaseConfig memory config = abi.decode(_config, (BaseConfig));

        if (poolInfo.start < block.timestamp) {
            revert AlreadyStarted();
        }

        if (config.start >= config.end) {
            revert InvalidEndTime();
        }

        if (config.asset == address(0)) {
            revert InvalidAddress();
        }

        if (config.raiseAmountTarget == 0 || config.saleAmount == 0 || config.userMinAmount == 0 || config.userMaxAmount == 0) {
            revert InvalidAmount();
        }

        if (config.claimStartTime < config.end) {
            revert InvalidEndTime();
        }

        poolInfo.start = config.start;
        poolInfo.end = config.end;
        poolInfo.asset = config.asset;
        poolInfo.raiseAsset = config.raiseAsset;
        poolInfo.raiseAmountTarget = config.raiseAmountTarget;
        poolInfo.saleAmount = config.saleAmount;
        poolInfo.userMinAmount = config.userMinAmount;
        poolInfo.userMaxAmount = config.userMaxAmount;
        poolInfo.whitelistEnabled = config.whitelistEnabled;
        poolInfo.claimStartTime = config.claimStartTime;
        
        emit SetRaisePoolConfig(
            config.asset,
            config.raiseAsset,
            config.raiseAmountTarget,
            config.saleAmount,
            config.userMinAmount,
            config.userMaxAmount,
            config.start,
            config.end,
            config.claimStartTime,
            config.whitelistEnabled
        );
    }

    function setEndTime(uint256 _end) public virtual onlyOwner {
        uint256 oldEnd = poolInfo.end;

        if (poolInfo.end < block.timestamp) {
            revert AlreadyStarted();
        }

        if (poolInfo.start >= _end) {
            revert InvalidEndTime();
        }
        poolInfo.end = _end;
        emit SetEndTime(oldEnd, _end);
    }

    function setClaimStartTime(uint256 _claimStartTime) public virtual onlyOwner {
        if (_claimStartTime < poolInfo.end) {
            revert InvalidEndTime();
        }
        uint256 oldClaimStartTime = poolInfo.claimStartTime;
        poolInfo.claimStartTime = _claimStartTime;
        emit SetClaimStartTime(oldClaimStartTime, _claimStartTime);
    }

    function recoverWrongToken(address _tokenAddress, uint256 _tokenAmount) public virtual onlyOwner {
        if (_tokenAddress == poolInfo.raiseAsset) {
            revert RecoverWrongTokenCannotBeRaisedAsset();
        }
        if (_tokenAddress == poolInfo.asset) {
            revert RecoverWrongTokenCannotBeAsset();
        }

        _transferTokenOut(VAULT, _tokenAddress, _tokenAmount);
        emit RecoverWrongToken(_tokenAddress, _tokenAmount);
    }    

    function setSignerAddress(address _signerAddress) public virtual onlyOwner {
        if (_signerAddress == address(0)) {
            revert InvalidSignerAddress();
        }
        address oldSignerAddress = signerAddress;
        signerAddress = _signerAddress;
        emit SetSignerAddress(oldSignerAddress, _signerAddress);
    }
}