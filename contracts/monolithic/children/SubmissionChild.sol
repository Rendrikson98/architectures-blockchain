// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../../shared/Types.sol";
import "../../shared/IPhaseContract.sol";

/**
 * @title SubmissionChild - Phase 2: Document Submission
 * @notice Standalone child contract with dense submission logic.
 */
contract SubmissionChild is ISubmissionChild {

    address public master;

    // --- Storage ---
    struct Document {
        uint256 docId;
        address submitter;
        string title;
        string description;
        bytes32 contentHash;
        bytes32 previousVersionHash;
        uint256 submittedAt;
        uint256 lastModifiedAt;
        uint256 version;
        uint256 fileSize;
        SubmissionStatus status;
        string[] keywords;
        mapping(address => bool) reviewers;
        uint256 reviewerCount;
    }

    struct SubmissionConfig {
        uint256 maxDocuments;
        uint256 maxFileSize;
        uint256 submissionDeadline;
        uint256 maxVersions;
        bool allowLateSubmissions;
        uint256 latePenaltyPercent;
        mapping(address => uint256) submissionCount;
    }

    mapping(uint256 => Document) internal documents;
    uint256 public documentCount;
    SubmissionConfig public submissionConfig;
    mapping(address => uint256[]) public submitterDocuments;

    modifier onlyMaster() {
        require(msg.sender == master, "Only master can call");
        _;
    }

    constructor(address _master) {
        master = _master;
        // Default config
        submissionConfig.maxDocuments = 100;
        submissionConfig.maxFileSize = 10 * 1024 * 1024; // 10MB
        submissionConfig.maxVersions = 10;
        submissionConfig.allowLateSubmissions = false;
        submissionConfig.latePenaltyPercent = 10;
    }

    function configureSubmission(
        uint256 _maxDocuments,
        uint256 _maxFileSize,
        uint256 _submissionDeadline,
        uint256 _maxVersions,
        bool _allowLateSubmissions,
        uint256 _latePenaltyPercent
    ) external override onlyMaster {
        require(_maxDocuments > 0, "Max documents must be positive");
        require(_maxFileSize > 0, "Max file size must be positive");
        require(_maxVersions > 0, "Max versions must be positive");
        require(_latePenaltyPercent <= 100, "Penalty cannot exceed 100%");

        submissionConfig.maxDocuments = _maxDocuments;
        submissionConfig.maxFileSize = _maxFileSize;
        submissionConfig.submissionDeadline = _submissionDeadline;
        submissionConfig.maxVersions = _maxVersions;
        submissionConfig.allowLateSubmissions = _allowLateSubmissions;
        submissionConfig.latePenaltyPercent = _latePenaltyPercent;
    }

    function submitDocument(
        address _submitter,
        string calldata _title,
        string calldata _description,
        bytes32 _contentHash,
        uint256 _fileSize,
        string[] calldata _keywords
    ) external override onlyMaster returns (uint256) {
        require(bytes(_title).length > 0 && bytes(_title).length <= 256, "Invalid title length");
        require(bytes(_description).length > 0 && bytes(_description).length <= 1024, "Invalid description length");
        require(_contentHash != bytes32(0), "Content hash required");
        require(_fileSize > 0 && _fileSize <= submissionConfig.maxFileSize, "Invalid file size");
        require(_keywords.length > 0 && _keywords.length <= 20, "Invalid keyword count");
        require(documentCount < submissionConfig.maxDocuments, "Max documents reached");

        if (submissionConfig.submissionDeadline > 0) {
            if (block.timestamp > submissionConfig.submissionDeadline) {
                require(submissionConfig.allowLateSubmissions, "Submission deadline passed");
            }
        }

        // Validate each keyword
        for (uint256 i = 0; i < _keywords.length; i++) {
            require(bytes(_keywords[i]).length > 0 && bytes(_keywords[i]).length <= 64, "Invalid keyword");
        }

        uint256 docId = documentCount;
        Document storage doc = documents[docId];
        doc.docId = docId;
        doc.submitter = _submitter;
        doc.title = _title;
        doc.description = _description;
        doc.contentHash = _contentHash;
        doc.previousVersionHash = bytes32(0);
        doc.submittedAt = block.timestamp;
        doc.lastModifiedAt = block.timestamp;
        doc.version = 1;
        doc.fileSize = _fileSize;
        doc.status = SubmissionStatus.Draft;
        doc.reviewerCount = 0;

        // Copy keywords
        for (uint256 i = 0; i < _keywords.length; i++) {
            doc.keywords.push(_keywords[i]);
        }

        submitterDocuments[_submitter].push(docId);
        submissionConfig.submissionCount[_submitter]++;
        documentCount++;

        emit DocumentSubmitted(docId, _submitter, _title, _contentHash, block.timestamp);
        return docId;
    }

    function updateDocumentVersion(
        address _submitter,
        uint256 _docId,
        bytes32 _newContentHash,
        uint256 _newFileSize,
        string calldata _updateDescription
    ) external override onlyMaster {
        require(_docId < documentCount, "Document does not exist");
        Document storage doc = documents[_docId];
        require(doc.submitter == _submitter, "Not the submitter");
        require(doc.version < submissionConfig.maxVersions, "Max versions reached");
        require(_newContentHash != bytes32(0), "Content hash required");
        require(_newContentHash != doc.contentHash, "Same content hash");
        require(_newFileSize > 0 && _newFileSize <= submissionConfig.maxFileSize, "Invalid file size");
        require(bytes(_updateDescription).length > 0, "Update description required");
        require(
            doc.status == SubmissionStatus.Draft ||
            doc.status == SubmissionStatus.Revised,
            "Cannot update in current status"
        );

        doc.previousVersionHash = doc.contentHash;
        doc.contentHash = _newContentHash;
        doc.fileSize = _newFileSize;
        doc.version++;
        doc.lastModifiedAt = block.timestamp;
        doc.description = _updateDescription;

        emit DocumentVersionUpdated(_docId, doc.version, _newContentHash, block.timestamp);
    }

    function assignReviewer(uint256 _docId, address _reviewer) external override onlyMaster {
        require(_docId < documentCount, "Document does not exist");
        require(_reviewer != address(0), "Invalid reviewer");
        Document storage doc = documents[_docId];
        require(!doc.reviewers[_reviewer], "Already a reviewer");
        require(_reviewer != doc.submitter, "Submitter cannot review own document");

        doc.reviewers[_reviewer] = true;
        doc.reviewerCount++;

        emit ReviewerAssigned(_docId, _reviewer, block.timestamp);
    }

    function changeDocumentStatus(uint256 _docId, SubmissionStatus _newStatus) external override onlyMaster {
        require(_docId < documentCount, "Document does not exist");
        Document storage doc = documents[_docId];
        SubmissionStatus oldStatus = doc.status;
        require(oldStatus != _newStatus, "Same status");

        // Validate status transitions
        if (_newStatus == SubmissionStatus.Submitted) {
            require(oldStatus == SubmissionStatus.Draft || oldStatus == SubmissionStatus.Revised, "Invalid transition to Submitted");
        } else if (_newStatus == SubmissionStatus.UnderReview) {
            require(oldStatus == SubmissionStatus.Submitted, "Invalid transition to UnderReview");
            require(doc.reviewerCount > 0, "No reviewers assigned");
        } else if (_newStatus == SubmissionStatus.Accepted) {
            require(oldStatus == SubmissionStatus.UnderReview, "Invalid transition to Accepted");
        } else if (_newStatus == SubmissionStatus.Rejected) {
            require(oldStatus == SubmissionStatus.UnderReview, "Invalid transition to Rejected");
        } else if (_newStatus == SubmissionStatus.Revised) {
            require(oldStatus == SubmissionStatus.Rejected, "Invalid transition to Revised");
        }

        doc.status = _newStatus;
        doc.lastModifiedAt = block.timestamp;

        emit DocumentStatusChanged(_docId, oldStatus, _newStatus, block.timestamp);
    }

    function getDocumentInfo(uint256 _docId) external view override returns (
        address submitter, string memory title, bytes32 contentHash,
        uint256 version, SubmissionStatus status, uint256 reviewerCount
    ) {
        require(_docId < documentCount, "Document does not exist");
        Document storage doc = documents[_docId];
        return (doc.submitter, doc.title, doc.contentHash, doc.version, doc.status, doc.reviewerCount);
    }

    function getSubmitterDocCount(address _submitter) external view override returns (uint256) {
        return submitterDocuments[_submitter].length;
    }

    function getDocumentCount() external view override returns (uint256) {
        return documentCount;
    }
}
