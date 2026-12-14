// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import { ERC20Burnable } from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import { ERC20Pausable } from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Pausable.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";

/// @title CrossChainToken
/// @notice ERC20 token designed to be CCIP-enabled through Chainlink's
///         official token-pool approach (BurnMintTokenPool).
/// @dev IMPORTANT: a normal ERC20 transfer is NOT a cross-chain transfer.
///      To move this token between chains with CCIP the token owner must,
///      on each chain: (1) deploy this token, (2) deploy/obtain a
///      BurnMintTokenPool for it, (3) register the pool in the
///      TokenAdminRegistry (claim admin via RegistryModuleOwnerCustom,
///      accept admin role, set pool), and (4) configure the pool with the
///      remote chain selector, remote pool and remote token. The pool then
///      burns tokens on the source chain and mints on the destination chain,
///      which is why minting is restricted to the owner and explicitly
///      authorized minters (the pool) and why `burn`/`burnFrom` exist with
///      the signatures CCIP pools expect. A supply cap bounds total minting
///      across the local deployment.
contract CrossChainToken is ERC20, ERC20Burnable, ERC20Pausable, Ownable {
    /// @notice Hard cap on total supply of this deployment.
    uint256 public immutable maxSupply;

    /// @notice Addresses allowed to mint besides the owner (e.g. CCIP pool).
    mapping(address account => bool authorized) public authorizedMinters;

    event MinterAuthorizationUpdated(address indexed account, bool authorized);
    event TokensMinted(address indexed to, uint256 amount);

    error ZeroAddress();
    error ZeroAmount();
    error MaxSupplyExceeded(uint256 requestedTotal, uint256 maxSupply);
    error NotAuthorizedToMint(address caller);
    error InvalidMaxSupply();

    constructor(
        string memory name_,
        string memory symbol_,
        uint256 maxSupply_,
        uint256 initialSupply,
        address initialHolder
    ) ERC20(name_, symbol_) Ownable(msg.sender) {
        if (maxSupply_ == 0) revert InvalidMaxSupply();
        if (initialSupply > maxSupply_) revert MaxSupplyExceeded(initialSupply, maxSupply_);
        maxSupply = maxSupply_;
        if (initialSupply > 0) {
            if (initialHolder == address(0)) revert ZeroAddress();
            _mint(initialHolder, initialSupply);
            emit TokensMinted(initialHolder, initialSupply);
        }
    }

    /// @notice Authorizes/deauthorizes a minter (typically the CCIP
    ///         BurnMintTokenPool for this token on this chain).
    function setMinterAuthorized(address account, bool authorized) external onlyOwner {
        if (account == address(0)) revert ZeroAddress();
        authorizedMinters[account] = authorized;
        emit MinterAuthorizationUpdated(account, authorized);
    }

    /// @notice Mints new tokens. Only the owner or an authorized minter
    ///         (CCIP token pool on the destination chain) may mint.
    function mint(address to, uint256 amount) external {
        if (msg.sender != owner() && !authorizedMinters[msg.sender]) {
            revert NotAuthorizedToMint(msg.sender);
        }
        if (to == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        uint256 newTotal = totalSupply() + amount;
        if (newTotal > maxSupply) revert MaxSupplyExceeded(newTotal, maxSupply);
        _mint(to, amount);
        emit TokensMinted(to, amount);
    }

    /// @notice Emergency pause of all token movements.
    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    // ERC20Pausable + ERC20 hook resolution.
    function _update(address from, address to, uint256 value) internal override(ERC20, ERC20Pausable) {
        super._update(from, to, value);
    }
}
