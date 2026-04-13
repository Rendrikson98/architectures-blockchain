// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IERC165
 * @notice ERC-165 standard interface detection.
 */
interface IERC165 {
    function supportsInterface(bytes4 interfaceId) external view returns (bool);
}
