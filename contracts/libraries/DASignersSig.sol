// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity >=0.8.0 <0.9.0;

import "./BN254.sol";

/**
 * @dev BN254 registration signature checks aligned with built-in da.rs / 0g-da-node.
 * Gamma order: hash || signature || pkG1 || pkG2 (not DAEntrance SubmissionLib order).
 */
library DASignersSig {
    using BN254 for BN254.G1Point;
    using BN254 for BN254.G2Point;

    bytes internal constant PUBKEY_REGISTRATION_DOMAIN = "0G_BN254_Pubkey_Registration";

    error InvalidSignature();

    function validatePubkeyRegistration(
        address signer,
        BN254.G1Point memory pkG1,
        BN254.G2Point memory pkG2,
        BN254.G1Point memory signature
    ) internal view {
        bytes32 digest = keccak256(
            abi.encodePacked(signer, bytes32(block.chainid), PUBKEY_REGISTRATION_DOMAIN)
        );
        BN254.G1Point memory hashPoint = BN254.hashToG1(digest);
        _validate(hashPoint, signature, pkG1, pkG2);
    }

    function validateEpochRegistration(
        address signer,
        uint256 nextEpoch,
        BN254.G1Point memory pkG1,
        BN254.G2Point memory pkG2,
        BN254.G1Point memory signature
    ) internal view {
        bytes32 digest = keccak256(abi.encodePacked(signer, uint64(nextEpoch), bytes32(block.chainid)));
        BN254.G1Point memory hashPoint = BN254.hashToG1(digest);
        _validate(hashPoint, signature, pkG1, pkG2);
    }

    function _validate(
        BN254.G1Point memory hashPoint,
        BN254.G1Point memory signature,
        BN254.G1Point memory pkG1,
        BN254.G2Point memory pkG2
    ) private view {
        uint256 gamma = _computeGamma(hashPoint, signature, pkG1, pkG2);
        (bool success, bool valid) = BN254.safePairing(
            signature.plus(pkG1.scalar_mul(gamma)),
            BN254.negGeneratorG2(),
            hashPoint.plus(BN254.generatorG1().scalar_mul(gamma)),
            pkG2,
            120000
        );
        if (!success || !valid) {
            revert InvalidSignature();
        }
    }

    function _computeGamma(
        BN254.G1Point memory hashPoint,
        BN254.G1Point memory signature,
        BN254.G1Point memory pkG1,
        BN254.G2Point memory pkG2
    ) private pure returns (uint256) {
        return
            uint256(
                keccak256(
                    abi.encodePacked(
                        hashPoint.X,
                        hashPoint.Y,
                        signature.X,
                        signature.Y,
                        pkG1.X,
                        pkG1.Y,
                        pkG2.X[0],
                        pkG2.X[1],
                        pkG2.Y[0],
                        pkG2.Y[1]
                    )
                )
            ) % BN254.FR_MODULUS;
    }
}
