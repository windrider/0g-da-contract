// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity >=0.8.0 <0.9.0;

import "./interface/IDASigners.sol";
import "./libraries/BN254.sol";
import "./libraries/DASignersSig.sol";

/**
 * @title DASigners
 * @notice External Solidity replacement for Conflux built-in da.rs Signers (0x0888...0003).
 * @dev Epoch clock is derived from eSpace block.number. Quorum materialization is paid by
 *      da-node via finalizeEpoch(); blob submitters only hit cheap ensureCurrentEpoch().
 */
contract DASigners is IDASigners {
    using BN254 for BN254.G1Point;

    uint256 public constant EPOCH_BLOCKS = 100;
    uint256 public constant NUM_SLICES = 3072;

    /// @dev Last epoch that has been finalized (quorum built or explicitly skipped).
    uint256 public currentEpoch;

    mapping(uint256 => uint256) private _quorumCountByEpoch;
    mapping(address => bool) private _signers;
    mapping(address => string) private _signerSocket;
    mapping(address => BN254.G1Point) private _pkG1;
    mapping(address => BN254.G2Point) private _pkG2;
    mapping(address => mapping(uint256 => bool)) private _registrations;
    address[] private _allSigners;
    mapping(uint256 => mapping(uint256 => address[])) private _epochQuorums;

    error NotRegisteredSigner();
    error SocketTooLong();
    error SignerMismatch();
    error QuorumNotFound();
    error QuorumNotReady();
    error RowOutOfBounds();

    constructor() {
        currentEpoch = block.number / EPOCH_BLOCKS;
    }

    /*=== views ===*/

    function expectedEpoch() public view returns (uint256) {
        return block.number / EPOCH_BLOCKS;
    }

    function epochNumber() external view returns (uint256) {
        return expectedEpoch();
    }

    function lastFinalizedEpoch() external view returns (uint256) {
        return currentEpoch;
    }

    function quorumCount(uint256 epoch) external view returns (uint256) {
        return _quorumCountByEpoch[epoch];
    }

    function isSigner(address account) external view returns (bool) {
        return _signers[account];
    }

    function getSigner(address[] memory accounts) external view returns (SignerDetail[] memory details) {
        uint256 n;
        for (uint256 i = 0; i < accounts.length; i++) {
            if (_signers[accounts[i]]) {
                n++;
            }
        }
        details = new SignerDetail[](n);
        uint256 j;
        for (uint256 i = 0; i < accounts.length; i++) {
            address account = accounts[i];
            if (!_signers[account]) {
                continue;
            }
            details[j] = SignerDetail({
                signer: account,
                socket: _signerSocket[account],
                pkG1: _pkG1[account],
                pkG2: _pkG2[account]
            });
            j++;
        }
    }

    function getQuorum(uint256 epoch, uint256 quorumId) external view returns (address[] memory) {
        address[] storage quorum = _epochQuorums[epoch][quorumId];
        if (quorum.length == 0) {
            return quorum;
        }
        // Virtual 3072-row quorum (round-robin); only registered signers are stored on-chain.
        address[] memory expanded = new address[](NUM_SLICES);
        for (uint256 i = 0; i < NUM_SLICES; i++) {
            expanded[i] = quorum[i % quorum.length];
        }
        return expanded;
    }

    function getQuorumRow(uint256 epoch, uint256 quorumId, uint32 rowIndex) external view returns (address) {
        address[] storage quorum = _epochQuorums[epoch][quorumId];
        if (quorum.length == 0) {
            revert QuorumNotFound();
        }
        if (rowIndex >= NUM_SLICES) {
            revert RowOutOfBounds();
        }
        return quorum[uint256(rowIndex) % quorum.length];
    }

    function registeredEpoch(address account, uint256 epoch) external view returns (bool) {
        return _registrations[account][epoch];
    }

    function getAggPkG1(
        uint256 epoch,
        uint256 quorumId,
        bytes memory quorumBitmap
    ) external view returns (BN254.G1Point memory aggPkG1, uint256 total, uint256 hit) {
        address[] storage quorumSigners = _epochQuorums[epoch][quorumId];
        if (quorumSigners.length == 0) {
            return (BN254.G1Point(0, 0), 0, 0);
        }
        total = NUM_SLICES;

        BN254.G1Point memory acc = BN254.G1Point(0, 0);
        for (uint256 i = 0; i < NUM_SLICES; i++) {
            uint256 byteIndex = i / 8;
            if (byteIndex >= quorumBitmap.length) {
                break;
            }
            if ((uint8(quorumBitmap[byteIndex]) & uint8(1 << (i % 8))) == 0) {
                continue;
            }
            hit++;
            address signerAddr = quorumSigners[i % quorumSigners.length];
            BN254.G1Point memory pk = _pkG1[signerAddr];
            if (BN254.isZero(acc)) {
                acc = pk;
            } else if (!BN254.isZero(pk)) {
                acc = acc.plus(pk);
            }
        }
        return (acc, total, hit);
    }

    /// @inheritdoc IDASigners
    function ensureCurrentEpoch() external view {
        if (_quorumCountByEpoch[expectedEpoch()] == 0) {
            revert QuorumNotReady();
        }
    }

    /*=== state-changing ===*/

    function registerSigner(SignerDetail memory signer, BN254.G1Point memory signature) external {
        if (msg.sender != signer.signer) {
            revert SignerMismatch();
        }
        DASignersSig.validatePubkeyRegistration(signer.signer, signer.pkG1, signer.pkG2, signature);

        _pkG1[signer.signer] = signer.pkG1;
        _pkG2[signer.signer] = signer.pkG2;
        _setSocket(signer.signer, signer.socket);

        if (!_signers[signer.signer]) {
            _signers[signer.signer] = true;
            _allSigners.push(signer.signer);
        }

        emit NewSigner(signer.signer, signer.pkG1, signer.pkG2);
    }

    function updateSocket(string memory socket) external {
        if (!_signers[msg.sender]) {
            revert NotRegisteredSigner();
        }
        _setSocket(msg.sender, socket);
        emit SocketUpdated(msg.sender, socket);
    }

    function registerNextEpoch(BN254.G1Point memory signature) external {
        if (!_signers[msg.sender]) {
            revert NotRegisteredSigner();
        }

        uint256 nextEpoch = expectedEpoch() + 1;
        DASignersSig.validateEpochRegistration(
            msg.sender,
            nextEpoch,
            _pkG1[msg.sender],
            _pkG2[msg.sender],
            signature
        );
        _registrations[msg.sender][nextEpoch] = true;
    }

    /**
     * @notice Advance one finalized epoch when the block clock has moved ahead.
     * @dev Permissionless: anyone may call. Heavy quorum writes; official ops keeper
     *      triggers this in production; da-nodes only register for upcoming epochs.
     */
    function finalizeEpoch() external {
        uint256 expected = expectedEpoch();
        if (currentEpoch >= expected) {
            return;
        }
        if (_allSigners.length == 0) {
            currentEpoch = expected;
            return;
        }
        _advanceEpoch(currentEpoch + 1);
    }

    /*=== internal ===*/

    function _advanceEpoch(uint256 epoch) private {
        address[] memory registered = _collectRegisteredSigners(epoch);
        if (registered.length == 0 && _allSigners.length > 0) {
            registered = _allSigners;
        }
        if (registered.length == 0) {
            _quorumCountByEpoch[epoch] = 0;
        } else {
            address[] storage quorum = _epochQuorums[epoch][0];
            delete _epochQuorums[epoch][0];
            for (uint256 i = 0; i < registered.length; i++) {
                quorum.push(registered[i]);
            }
            _quorumCountByEpoch[epoch] = 1;
        }
        currentEpoch = epoch;
    }

    function _collectRegisteredSigners(uint256 epoch) private view returns (address[] memory registered) {
        uint256 count;
        for (uint256 i = 0; i < _allSigners.length; i++) {
            if (_registrations[_allSigners[i]][epoch]) {
                count++;
            }
        }
        registered = new address[](count);
        uint256 j;
        for (uint256 i = 0; i < _allSigners.length; i++) {
            address signer = _allSigners[i];
            if (_registrations[signer][epoch]) {
                registered[j++] = signer;
            }
        }
    }

    function _setSocket(address signer, string memory socket) private {
        bytes memory socketBytes = bytes(socket);
        if (socketBytes.length > 64) {
            revert SocketTooLong();
        }
        _signerSocket[signer] = socket;
    }
}
