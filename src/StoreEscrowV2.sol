// SPDX-License-Identifier: MIT
pragma solidity ^0.8.31;

import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title StoreEscrowV2
/// @notice Isolated per-merchant Base USDC escrow. Deployed as an EIP-1167 clone.
/// @dev Locked commissions are never withdrawable by the merchant. `release` is permissionless after `unlockAt`.
contract StoreEscrowV2 is Initializable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint16 public constant MIN_LOCK_DAYS = 14;
    uint16 public constant MAX_LOCK_DAYS = 30;
    uint256 public constant WITHDRAW_FLOOR_MULTIPLIER = 5;
    uint256 public constant CLOSING_FLOOR_MULTIPLIER = 3;

    enum ReservationStatus {
        None,
        Locked,
        Released,
        Cancelled
    }

    struct Reservation {
        address affiliate;
        address recruiter;
        uint256 affiliateAmt;
        uint256 platformAmt;
        uint256 recruiterAmt;
        uint64 unlockAt;
        ReservationStatus status;
    }

    IERC20 public usdc;
    address public merchant;
    address public operator;
    address public platformTreasury;
    address public owner;
    uint256 public maxOrderPayout;
    uint16 public lockDurationDays;
    uint256 public dailyCap;

    uint256 public totalLockedUsdc;
    uint256 public reservedToday;
    uint256 public reservedDay;

    bool public shutdownPaused;
    uint64 public shutdownInitiatedAt;
    uint16 public shutdownLockDays;

    mapping(bytes32 => Reservation) private _reservations;

    event CommissionReserved(
        bytes32 indexed orderHash,
        address indexed affiliate,
        address recruiter,
        uint256 affiliateAmt,
        uint256 platformAmt,
        uint256 recruiterAmt,
        uint64 unlockAt
    );
    event ReservationReduced(
        bytes32 indexed orderHash, uint256 newAffiliateAmt, uint256 newPlatformAmt, uint256 newRecruiterAmt
    );
    event ReservationCancelled(bytes32 indexed orderHash, uint256 unlockedAmount);
    event Released(
        bytes32 indexed orderHash,
        address indexed affiliate,
        address platformTreasury,
        address recruiter,
        uint256 affiliateAmt,
        uint256 platformAmt,
        uint256 recruiterAmt,
        address caller
    );
    event LockDurationUpdated(uint16 previousDays, uint16 newDays);
    event WithdrawnAboveFloor(address indexed merchant, uint256 amount);
    event ShutdownPauseInitiated(uint64 initiatedAt, uint16 lockDurationDays);
    event ClosingFloorWithdrawn(address indexed merchant, uint256 amount);

    error Unauthorized();
    error ZeroAddress();
    error ZeroAmount();
    error InvalidLockDuration();
    error InvalidAffiliate();
    error OrderAlreadyUsed();
    error ExceedsMaxOrderPayout();
    error DailyCapExceeded();
    error InsufficientEscrow();
    error ReservationNotLocked();
    error UnlockNotReached();
    error AmountsNotReduced();
    error NotProportional();
    error FloorBreach();
    error BelowClosingFloor();
    error StorePaused();
    error NotPaused();
    error TimelockActive();
    error UnlockAtInPast();

    modifier onlyOperator() {
        if (msg.sender != operator) revert Unauthorized();
        _;
    }

    modifier onlyMerchant() {
        if (msg.sender != merchant) revert Unauthorized();
        _;
    }

    modifier onlyMerchantOrOwner() {
        if (msg.sender != merchant && msg.sender != owner) revert Unauthorized();
        _;
    }

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(
        address usdc_,
        address merchant_,
        address operator_,
        address platformTreasury_,
        address owner_,
        uint256 maxOrderPayout_,
        uint16 lockDurationDays_,
        uint256 dailyCap_
    ) external initializer {
        if (
            usdc_ == address(0) || merchant_ == address(0) || operator_ == address(0) || platformTreasury_ == address(0)
                || owner_ == address(0)
        ) {
            revert ZeroAddress();
        }
        if (lockDurationDays_ < MIN_LOCK_DAYS || lockDurationDays_ > MAX_LOCK_DAYS) revert InvalidLockDuration();
        if (maxOrderPayout_ == 0 || dailyCap_ == 0) revert ZeroAmount();

        usdc = IERC20(usdc_);
        merchant = merchant_;
        operator = operator_;
        platformTreasury = platformTreasury_;
        owner = owner_;
        maxOrderPayout = maxOrderPayout_;
        lockDurationDays = lockDurationDays_;
        dailyCap = dailyCap_;
    }

    function unencumberedBalance() public view returns (uint256) {
        uint256 bal = usdc.balanceOf(address(this));
        uint256 locked = totalLockedUsdc;
        if (bal < locked) return 0;
        return bal - locked;
    }

    function getReservation(bytes32 orderHash) external view returns (Reservation memory) {
        return _reservations[orderHash];
    }

    function reservationStatus(bytes32 orderHash) external view returns (ReservationStatus) {
        return _reservations[orderHash].status;
    }

    /// @notice Operator locks USDC for a paid order. `unlockAt` is stored immutably on the reservation.
    function reserveCommission(
        bytes32 orderHash,
        address affiliate,
        address recruiter,
        uint256 affiliateAmt,
        uint256 platformAmt,
        uint256 recruiterAmt,
        uint64 unlockAt
    ) external nonReentrant onlyOperator {
        if (shutdownPaused) revert StorePaused();
        if (affiliate == address(0)) revert InvalidAffiliate();
        if (recruiterAmt > 0 && recruiter == address(0)) revert ZeroAddress();
        if (_reservations[orderHash].status != ReservationStatus.None) revert OrderAlreadyUsed();
        // Unlock windows are day-scale; validator timestamp drift cannot move a 14–30 day lock.
        // forge-lint: disable-next-line(block-timestamp)
        if (unlockAt < block.timestamp) revert UnlockAtInPast();

        uint256 total = affiliateAmt + platformAmt + recruiterAmt;
        if (total == 0) revert ZeroAmount();
        if (total > maxOrderPayout) revert ExceedsMaxOrderPayout();

        uint256 day = block.timestamp / 1 days;
        // Daily cap buckets are calendar days; a few seconds of drift cannot skip a day.
        // forge-lint: disable-next-line(block-timestamp)
        if (day != reservedDay) {
            reservedDay = day;
            reservedToday = 0;
        }
        if (reservedToday + total > dailyCap) revert DailyCapExceeded();
        uint256 unencumbered = unencumberedBalance();
        if (unencumbered < total) revert InsufficientEscrow();
        // Keep a 3× max-payout buffer. A lock that would land on or below that floor is refused.
        if (unencumbered - total <= CLOSING_FLOOR_MULTIPLIER * maxOrderPayout) revert BelowClosingFloor();

        reservedToday += total;
        totalLockedUsdc += total;
        _reservations[orderHash] = Reservation({
            affiliate: affiliate,
            recruiter: recruiter,
            affiliateAmt: affiliateAmt,
            platformAmt: platformAmt,
            recruiterAmt: recruiterAmt,
            unlockAt: unlockAt,
            status: ReservationStatus.Locked
        });

        emit CommissionReserved(orderHash, affiliate, recruiter, affiliateAmt, platformAmt, recruiterAmt, unlockAt);
    }

    /// @notice Reduce a locked reservation. Amounts must stay proportional across all three buckets.
    /// @dev Pass zeros to fully cancel. Existing `unlockAt` is unchanged.
    function cancelOrReduceReservation(
        bytes32 orderHash,
        uint256 newAffiliateAmt,
        uint256 newPlatformAmt,
        uint256 newRecruiterAmt
    ) external nonReentrant onlyOperator {
        _cancelOrReduce(orderHash, newAffiliateAmt, newPlatformAmt, newRecruiterAmt);
    }

    /// @notice Fully cancel a locked reservation and return the locked USDC to the unencumbered balance.
    function cancelReservation(bytes32 orderHash) external nonReentrant onlyOperator {
        _cancelOrReduce(orderHash, 0, 0, 0);
    }

    /// @notice Permissionless payout once `block.timestamp >= unlockAt` and the reservation is still locked.
    function release(bytes32 orderHash) external nonReentrant {
        Reservation storage reservation = _reservations[orderHash];
        if (reservation.status != ReservationStatus.Locked) revert ReservationNotLocked();
        // Permissionless release is gated on the stored unlock timestamp by design.
        // forge-lint: disable-next-line(block-timestamp)
        if (block.timestamp < reservation.unlockAt) revert UnlockNotReached();

        uint256 affiliateAmt = reservation.affiliateAmt;
        uint256 platformAmt = reservation.platformAmt;
        uint256 recruiterAmt = reservation.recruiterAmt;
        address affiliate = reservation.affiliate;
        address recruiter = reservation.recruiter;
        uint256 total = affiliateAmt + platformAmt + recruiterAmt;

        reservation.status = ReservationStatus.Released;
        totalLockedUsdc -= total;

        if (affiliateAmt > 0) usdc.safeTransfer(affiliate, affiliateAmt);
        if (platformAmt > 0) usdc.safeTransfer(platformTreasury, platformAmt);
        if (recruiterAmt > 0) usdc.safeTransfer(recruiter, recruiterAmt);

        emit Released(
            orderHash, affiliate, platformTreasury, recruiter, affiliateAmt, platformAmt, recruiterAmt, msg.sender
        );
    }

    /// @notice Merchant or owner updates the lock window for future reservations only.
    function updateLockDurationDays(uint16 newDays) external onlyMerchantOrOwner {
        if (newDays < MIN_LOCK_DAYS || newDays > MAX_LOCK_DAYS) revert InvalidLockDuration();
        uint16 previous = lockDurationDays;
        lockDurationDays = newDays;
        emit LockDurationUpdated(previous, newDays);
    }

    /// @notice Instant merchant withdrawal that keeps `unencumberedBalance() - amount >= 5 * maxOrderPayout`.
    function withdrawAboveFloor(uint256 amount) external nonReentrant onlyMerchant {
        if (amount == 0) revert ZeroAmount();
        uint256 unencumbered = unencumberedBalance();
        if (unencumbered < amount) revert InsufficientEscrow();
        if (unencumbered - amount < WITHDRAW_FLOOR_MULTIPLIER * maxOrderPayout) revert FloorBreach();
        usdc.safeTransfer(merchant, amount);
        emit WithdrawnAboveFloor(merchant, amount);
    }

    /// @notice Merchant pauses the store and starts the closing-floor timelock.
    function initiateShutdownPause() external onlyMerchant {
        if (shutdownPaused) revert StorePaused();
        shutdownPaused = true;
        // casting to 'uint64' is safe because unix timestamps fit in uint64 until year 584942417355
        // forge-lint: disable-next-line(unsafe-typecast)
        shutdownInitiatedAt = uint64(block.timestamp);
        shutdownLockDays = lockDurationDays;
        emit ShutdownPauseInitiated(shutdownInitiatedAt, shutdownLockDays);
    }

    /// @notice After the pause timelock, merchant may withdraw only unencumbered USDC. Locked orders stay intact.
    function withdrawClosingFloor() external nonReentrant onlyMerchant {
        if (!shutdownPaused) revert NotPaused();
        uint256 readyAt = uint256(shutdownInitiatedAt) + uint256(shutdownLockDays) * 1 days;
        // Closing-floor timelock is measured in days, not seconds.
        // forge-lint: disable-next-line(block-timestamp)
        if (block.timestamp < readyAt) revert TimelockActive();

        uint256 amount = unencumberedBalance();
        if (amount == 0) revert ZeroAmount();
        usdc.safeTransfer(merchant, amount);
        emit ClosingFloorWithdrawn(merchant, amount);
    }

    function _cancelOrReduce(
        bytes32 orderHash,
        uint256 newAffiliateAmt,
        uint256 newPlatformAmt,
        uint256 newRecruiterAmt
    ) internal {
        Reservation storage reservation = _reservations[orderHash];
        if (reservation.status != ReservationStatus.Locked) revert ReservationNotLocked();

        uint256 oldAffiliate = reservation.affiliateAmt;
        uint256 oldPlatform = reservation.platformAmt;
        uint256 oldRecruiter = reservation.recruiterAmt;
        uint256 oldTotal = oldAffiliate + oldPlatform + oldRecruiter;
        uint256 newTotal = newAffiliateAmt + newPlatformAmt + newRecruiterAmt;

        if (newTotal >= oldTotal) revert AmountsNotReduced();
        // A partial refund must leave at least 1% of the reservation. Anything smaller must fully cancel.
        if (newTotal != 0 && newTotal < oldTotal / 100) revert AmountsNotReduced();
        if (newAffiliateAmt > oldAffiliate || newPlatformAmt > oldPlatform || newRecruiterAmt > oldRecruiter) {
            revert AmountsNotReduced();
        }
        // Keep a locked reservation from rounding a previously funded split down to zero.
        if (newTotal != 0 && ((oldAffiliate > 0 && newAffiliateAmt == 0) || (oldRecruiter > 0 && newRecruiterAmt == 0))) {
            revert NotProportional();
        }

        // Each bucket must keep the same remaining ratio, allowing 1 unit of integer rounding dust.
        if (!_proportional(oldAffiliate, newAffiliateAmt, oldTotal, newTotal)) revert NotProportional();
        if (!_proportional(oldPlatform, newPlatformAmt, oldTotal, newTotal)) revert NotProportional();
        if (!_proportional(oldRecruiter, newRecruiterAmt, oldTotal, newTotal)) revert NotProportional();

        uint256 unlocked = oldTotal - newTotal;
        totalLockedUsdc -= unlocked;

        if (newTotal == 0) {
            reservation.affiliateAmt = 0;
            reservation.platformAmt = 0;
            reservation.recruiterAmt = 0;
            reservation.status = ReservationStatus.Cancelled;
            emit ReservationCancelled(orderHash, unlocked);
        } else {
            reservation.affiliateAmt = newAffiliateAmt;
            reservation.platformAmt = newPlatformAmt;
            reservation.recruiterAmt = newRecruiterAmt;
            emit ReservationReduced(orderHash, newAffiliateAmt, newPlatformAmt, newRecruiterAmt);
        }
    }

    function _proportional(uint256 oldAmt, uint256 newAmt, uint256 oldTotal, uint256 newTotal)
        internal
        pure
        returns (bool)
    {
        uint256 left = newAmt * oldTotal;
        uint256 right = oldAmt * newTotal;
        uint256 diff = left > right ? left - right : right - left;
        return diff < oldTotal;
    }
}
