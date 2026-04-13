// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {LibAppStorage} from "../libraries/LibAppStorage.sol";

/**
 * @title SubmissionFacet
 * @notice Diamond facet implementing Phase 2: Submission.
 */
contract SubmissionFacet {

    event DocumentSubmitted(uint256 indexed docId, address indexed submitter, string title, bytes32 contentHash, uint256 timestamp);
    event DocumentStatusChanged(uint256 indexed docId, LibAppStorage.SubmissionStatus oldStatus, LibAppStorage.SubmissionStatus newStatus, uint256 timestamp);
    event DocumentVersionUpdated(uint256 indexed docId, uint256 newVersion, bytes32 newContentHash, uint256 timestamp);
    event ReviewerAssigned(uint256 indexed docId, address indexed reviewer, uint256 timestamp);

    modifier onlyAdmin() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].role == LibAppStorage.ParticipantRole.Admin, "SubmissionFacet: not admin");
        require(s.participants[msg.sender].isActive, "SubmissionFacet: not active");
        _;
    }

    modifier onlyActive() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(s.participants[msg.sender].isActive, "SubmissionFacet: not active participant");
        _;
    }

    modifier notClosed() {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(!s.isClosed, "SubmissionFacet: process closed");
        require(s.currentState != LibAppStorage.ProcessState.Cancelled, "SubmissionFacet: cancelled");
        _;
    }

    function configureSubmission(
        uint256 _maxDocs, uint256 _maxFileSize, uint256 _deadline,
        uint256 _maxVersions, bool _allowLate, uint256 _latePenalty
    ) external onlyAdmin notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(_maxDocs > 0 && _maxDocs <= 1000, "Submission: invalid max docs");
        require(_maxFileSize > 0, "Submission: invalid max file size");
        require(_deadline > block.timestamp, "Submission: deadline must be future");
        require(_maxVersions > 0 && _maxVersions <= 100, "Submission: invalid max versions");
        require(_latePenalty <= 100, "Submission: penalty must be <= 100");

        s.submissionConfig.maxDocuments = _maxDocs;
        s.submissionConfig.maxFileSize = _maxFileSize;
        s.submissionConfig.submissionDeadline = _deadline;
        s.submissionConfig.maxVersions = _maxVersions;
        s.submissionConfig.allowLateSubmissions = _allowLate;
        s.submissionConfig.latePenaltyPercent = _latePenalty;
    }

    function submitDocument(
        string calldata _title, string calldata _description,
        bytes32 _contentHash, uint256 _fileSize, string[] calldata _keywords
    ) external onlyActive notClosed returns (uint256) {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        require(
            s.currentState == LibAppStorage.ProcessState.Submission ||
            s.currentState == LibAppStorage.ProcessState.Registration,
            "Submission: not in submission phase"
        );
        require(bytes(_title).length > 0 && bytes(_title).length <= 256, "Submission: invalid title");
        require(bytes(_description).length > 0 && bytes(_description).length <= 2048, "Submission: invalid desc");
        require(_contentHash != bytes32(0), "Submission: invalid content hash");
        require(_fileSize > 0 && _fileSize <= s.submissionConfig.maxFileSize, "Submission: invalid file size");
        require(_keywords.length > 0 && _keywords.length <= 20, "Submission: invalid keywords");
        require(s.documentCount < s.submissionConfig.maxDocuments, "Submission: max docs reached");

        if (block.timestamp > s.submissionConfig.submissionDeadline) {
            require(s.submissionConfig.allowLateSubmissions, "Submission: deadline passed");
        }

        uint256 docId = s.documentCount++;
        LibAppStorage.Document storage doc = s.documents[docId];
        doc.docId = docId;
        doc.submitter = msg.sender;
        doc.title = _title;
        doc.description = _description;
        doc.contentHash = _contentHash;
        doc.submittedAt = block.timestamp;
        doc.lastModifiedAt = block.timestamp;
        doc.version = 1;
        doc.fileSize = _fileSize;
        doc.status = LibAppStorage.SubmissionStatus.Submitted;
        doc.keywords = _keywords;

        s.submitterDocuments[msg.sender].push(docId);
        s.submissionConfig.submissionCount[msg.sender]++;

        emit DocumentSubmitted(docId, msg.sender, _title, _contentHash, block.timestamp);
        return docId;
    }

    function updateDocumentVersion(
        uint256 _docId, bytes32 _newContentHash, uint256 _newFileSize, string calldata _newDescription
    ) external onlyActive notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.Document storage doc = s.documents[_docId];
        require(doc.submitter == msg.sender, "Submission: not submitter");
        require(doc.status != LibAppStorage.SubmissionStatus.Accepted, "Submission: cannot update accepted");
        require(doc.version < s.submissionConfig.maxVersions, "Submission: max versions reached");
        require(_newContentHash != bytes32(0) && _newContentHash != doc.contentHash, "Submission: invalid hash");
        require(_newFileSize > 0 && _newFileSize <= s.submissionConfig.maxFileSize, "Submission: invalid size");

        doc.previousVersionHash = doc.contentHash;
        doc.contentHash = _newContentHash;
        doc.fileSize = _newFileSize;
        doc.description = _newDescription;
        doc.version++;
        doc.lastModifiedAt = block.timestamp;
        doc.status = LibAppStorage.SubmissionStatus.Revised;

        emit DocumentVersionUpdated(_docId, doc.version, _newContentHash, block.timestamp);
    }

    function assignReviewer(uint256 _docId, address _reviewer) external onlyAdmin notClosed {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.Document storage doc = s.documents[_docId];
        require(doc.submitter != address(0), "Submission: doc not found");
        require(!doc.reviewers[_reviewer], "Submission: already assigned");
        require(s.participants[_reviewer].isActive, "Submission: reviewer not active");
        require(doc.submitter != _reviewer, "Submission: cannot self-review");

        doc.reviewers[_reviewer] = true;
        doc.reviewerCount++;
        emit ReviewerAssigned(_docId, _reviewer, block.timestamp);
    }

    function changeDocumentStatus(uint256 _docId, LibAppStorage.SubmissionStatus _newStatus)
        external onlyAdmin notClosed
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.Document storage doc = s.documents[_docId];
        require(doc.submitter != address(0), "Submission: doc not found");
        LibAppStorage.SubmissionStatus oldStatus = doc.status;
        require(oldStatus != _newStatus, "Submission: same status");

        doc.status = _newStatus;
        doc.lastModifiedAt = block.timestamp;
        emit DocumentStatusChanged(_docId, oldStatus, _newStatus, block.timestamp);
    }

    function getDocumentInfo(uint256 _docId)
        external view returns (
            address submitter, string memory title, bytes32 contentHash,
            uint256 version, LibAppStorage.SubmissionStatus status, uint256 fileSize
        )
    {
        LibAppStorage.AppStorage storage s = LibAppStorage.appStorage();
        LibAppStorage.Document storage doc = s.documents[_docId];
        return (doc.submitter, doc.title, doc.contentHash, doc.version, doc.status, doc.fileSize);
    }

    function getSubmitterDocCount(address _submitter) external view returns (uint256) {
        return LibAppStorage.appStorage().submitterDocuments[_submitter].length;
    }
}
