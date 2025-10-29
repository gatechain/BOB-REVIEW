// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
contract RaisePoolFactoryNew is OwnableUpgradeable, UUPSUpgradeable {
    error InvalidSignerAddress();
    error InvalidPoolType();
    
    event SetSignerAddress(address indexed oldSignerAddress, address indexed newSignerAddress);
    event TemplateUpdated(uint256 indexed poolType, address indexed template);

    // 池类型常量
    uint256 public constant POOL_TYPE_STANDARD = 1;
    uint256 public constant POOL_TYPE_NOT_DISTRIBUTE = 2;

    // 使用 uint 作为 key 的 mapping
    mapping(uint256 => address) public templates;
    
    // 池类型映射
    mapping(address => uint256) public poolTypes;
    
    address public signerAddress;
    address[] public pools;

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(address _owner, address _signerAddress) external initializer {
        __Ownable_init(_owner);
        __UUPSUpgradeable_init();
        signerAddress = _signerAddress;
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    function createIDO(
        bytes calldata _params,  // 通用参数（不同池类型编码不同）
        uint256 _poolType
    ) external onlyOwner {
        address template = templates[_poolType];
        require(template != address(0), "Invalid pool type");

        // Salt 使用参数和池类型
        bytes32 salt = keccak256(abi.encode(owner(), signerAddress, _params, _poolType));

        address pool = Clones.cloneDeterministic(template, salt);

        // 调用池的 initialize，传入通用 bytes 参数
        bytes memory callData = abi.encodeWithSelector(
            bytes4(keccak256("initialize(bytes,address,address)")),
            owner(),
            signerAddress,
            _params
        );
        (bool success, ) = pool.call(callData);
        require(success, "Initialize failed");

        pools.push(pool);
        poolTypes[pool] = _poolType;
    }

    function computeAddress(bytes calldata _params, uint256 _poolType) external view returns (address) {
        address template = templates[_poolType];
        require(template != address(0), "Invalid pool type");

        bytes32 salt = keccak256(abi.encode(owner(), signerAddress, _params, _poolType));

        return Clones.predictDeterministicAddress(template, salt);
    }

    function getPools() external view returns (address[] memory) {
        return pools;
    }


    // 获取模板地址
    function getTemplate(uint256 _poolType) external view returns (address) {
        return templates[_poolType];
    }

    // 检查池类型是否存在
    function isValidPoolType(uint256 _poolType) external view returns (bool) {
        return templates[_poolType] != address(0);
    }

    function setTemplate(uint256 _poolType, address _template) external onlyOwner {
        require(_template != address(0), "Invalid template address");
        templates[_poolType] = _template;
        emit TemplateUpdated(_poolType, _template);
    }

    function setSignerAddress(address _signerAddress) external onlyOwner {
        if (_signerAddress == address(0)) {
            revert InvalidSignerAddress();
        }
        address oldSignerAddress = signerAddress;
        signerAddress = _signerAddress;
        emit SetSignerAddress(oldSignerAddress, _signerAddress);
    }
}
