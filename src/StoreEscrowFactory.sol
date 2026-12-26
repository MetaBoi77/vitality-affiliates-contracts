// SPDX-License-Identifier: MIT
pragma solidity ^0.8.31;

import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {StoreEscrowV2} from "./StoreEscrowV2.sol";

/// @title StoreEscrowFactory
/// @notice EIP-1167 clones factory that deploys an isolated StoreEscrowV2 per merchant.
contract StoreEscrowFactory {
    using Clones for address;

    address public immutable implementation;
    address public immutable usdc;
    address public immutable operator;
    address public immutable platformTreasury;
    address public immutable owner;

    mapping(address => address) public escrowOfMerchant;
    address[] public allEscrows;

    event StoreEscrowDeployed(
        address indexed escrow,
        address indexed merchant,
        uint256 maxOrderPayout,
        uint16 lockDurationDays,
        uint256 dailyCap
    );

    error ZeroAddress();
    error Unauthorized();
    error EscrowAlreadyDeployed();

    constructor(address usdc_, address operator_, address platformTreasury_, address owner_) {
        if (usdc_ == address(0) || operator_ == address(0) || platformTreasury_ == address(0) || owner_ == address(0)) {
            revert ZeroAddress();
        }
        usdc = usdc_;
        operator = operator_;
        platformTreasury = platformTreasury_;
        owner = owner_;
        implementation = address(new StoreEscrowV2());
    }

    function escrowCount() external view returns (uint256) {
        return allEscrows.length;
    }

    /// @notice Deploy and initialize a dedicated escrow clone for `merchant`.
    /// @dev Callable by the merchant, the factory owner, or the operator.
    function deployStoreEscrow(address merchant, uint256 maxOrderPayout, uint16 lockDurationDays, uint256 dailyCap)
        external
        returns (address escrow)
    {
        if (merchant == address(0)) revert ZeroAddress();
        if (msg.sender != merchant && msg.sender != owner && msg.sender != operator) revert Unauthorized();
        if (escrowOfMerchant[merchant] != address(0)) revert EscrowAlreadyDeployed();

        escrow = implementation.clone();
        // Record the clone before initialize so a reentrant deploy cannot mint a second escrow for this merchant.
        escrowOfMerchant[merchant] = escrow;
        allEscrows.push(escrow);

        StoreEscrowV2(escrow).initialize(
            usdc, merchant, operator, platformTreasury, owner, maxOrderPayout, lockDurationDays, dailyCap
        );

        // initialize targets this factory's own StoreEscrowV2 implementation, which cannot reenter the factory.
        // forge-lint: disable-next-line(reentrancy-events)
        emit StoreEscrowDeployed(escrow, merchant, maxOrderPayout, lockDurationDays, dailyCap);
    }
}
