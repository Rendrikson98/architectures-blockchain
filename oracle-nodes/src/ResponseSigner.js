/**
 * Response Signer Service
 * Signs oracle responses using ECDSA — identical to energy-oracle-network implementation.
 * Signs keccak256(abi.encodePacked(requestId, value)) matching OracleAggregator.sol verification.
 */

const { ethers } = require('ethers');

class ResponseSigner {
    constructor(wallet) {
        this.wallet = wallet;
    }

    async signResponse(requestId, value) {
        const messageHash = ethers.solidityPackedKeccak256(
            ['uint256', 'uint256'],
            [requestId, value]
        );
        const signature = await this.wallet.signMessage(ethers.getBytes(messageHash));
        return signature;
    }

    verifySignature(requestId, value, signature) {
        const messageHash = ethers.solidityPackedKeccak256(
            ['uint256', 'uint256'],
            [requestId, value]
        );
        const ethSignedHash = ethers.hashMessage(ethers.getBytes(messageHash));
        return ethers.recoverAddress(ethSignedHash, signature);
    }

    getAddress() {
        return this.wallet.address;
    }
}

module.exports = ResponseSigner;
