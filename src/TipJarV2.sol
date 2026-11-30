// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title TipJarV2 - multi-creator tipping in ETH or allowlisted ERC-20 stablecoins
/// @notice Creators register, supporters tip them, and creators pull (withdraw) their own funds.
/// @dev The owner can only manage the token allowlist and the minimum ETH tip. The owner can NOT move creator funds.
contract TipJarV2 is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @dev address(0) is used as the "token" address for ETH
    address public constant ETH = address(0);

    uint256 public minTipWei; // minimum ETH tip
    mapping(address => bool) public isCreator; // registered creators
    mapping(address => bool) public allowedToken; // ERC-20s the jar accepts
    mapping(address => mapping(address => uint256)) public balances; // creator => token => withdrawable amount
    mapping(address => mapping(address => uint256)) public totalTipped; // tipper => token => lifetime total

    event CreatorRegistered(address indexed creator);
    event Tipped(address indexed from, address indexed creator, address indexed token, uint256 amount);
    event Withdrawn(address indexed creator, address indexed token, uint256 amount);
    event TokenAllowed(address indexed token, bool allowed);
    event MinTipUpdated(uint256 minTipWei);

    error AlreadyRegistered();
    error NotACreator();
    error TipTooSmall();
    error TokenNotAllowed();
    error ZeroAmount();
    error NothingToWithdraw();
    error EthTransferFailed();

    constructor(uint256 _minTipWei) Ownable(msg.sender) {
        minTipWei = _minTipWei;
    }

    // ---------------- creators ----------------

    function registerCreator() external {
        if (isCreator[msg.sender]) revert AlreadyRegistered();
        isCreator[msg.sender] = true;
        emit CreatorRegistered(msg.sender);
    }

    // ---------------- tipping ----------------

    function tipETH(address creator) external payable {
        if (!isCreator[creator]) revert NotACreator();
        if (msg.value == 0 || msg.value < minTipWei) revert TipTooSmall();

        balances[creator][ETH] += msg.value;
        totalTipped[msg.sender][ETH] += msg.value;
        emit Tipped(msg.sender, creator, ETH, msg.value);
    }

    /// @notice Tipper must call token.approve(address(this), amount) first.
    function tipToken(address creator, address token, uint256 amount) external nonReentrant {
        if (!isCreator[creator]) revert NotACreator();
        if (!allowedToken[token]) revert TokenNotAllowed();
        if (amount == 0) revert ZeroAmount();

        // Credit the amount that actually arrived, not the amount requested.
        uint256 before = IERC20(token).balanceOf(address(this));
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        uint256 received = IERC20(token).balanceOf(address(this)) - before;

        balances[creator][token] += received;
        totalTipped[msg.sender][token] += received;
        emit Tipped(msg.sender, creator, token, received);
    }

    // ---------------- withdrawals (pull payments) ----------------

    /// @param token address(0) for ETH, otherwise the ERC-20 address
    function withdraw(address token) external nonReentrant {
        uint256 amount = balances[msg.sender][token];
        if (amount == 0) revert NothingToWithdraw();

        // Checks-Effects-Interactions: zero the balance BEFORE sending funds
        balances[msg.sender][token] = 0;

        if (token == ETH) {
            (bool ok,) = payable(msg.sender).call{value: amount}("");
            if (!ok) revert EthTransferFailed();
        } else {
            IERC20(token).safeTransfer(msg.sender, amount);
        }
        emit Withdrawn(msg.sender, token, amount);
    }

    // ---------------- admin (owner) ----------------

    function setAllowedToken(address token, bool allowed) external onlyOwner {
        allowedToken[token] = allowed;
        emit TokenAllowed(token, allowed);
    }

    function setMinTip(uint256 _minTipWei) external onlyOwner {
        minTipWei = _minTipWei;
        emit MinTipUpdated(_minTipWei);
    }
}
