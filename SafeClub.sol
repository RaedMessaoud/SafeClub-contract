// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract SafeClub is Ownable, ReentrancyGuard {
    // =========================================================================
    //                                  TYPES
    // =========================================================================

    enum ProposalState { Pending, Accepted, Rejected, Executed, Expired }

    struct Proposal {
        uint256 id;
        address payable recipient;
        uint256 amount;
        string description;
        uint256 deadline;
        uint256 votesFor;
        uint256 votesAgainst;
        ProposalState state;

    }

    // =========================================================================
    //                                 STORAGE
    // =========================================================================

    uint256 public nextProposalId = 1;
    uint256 public requiredVotes; // Minimum number of votes required for a proposal to be accepted
    uint256 public proposalDuration = 7 days; // Default duration for a proposal to be active

    // List of club members
    mapping(address => bool) public isMember;
    address[] public members;

    // Proposals storage
        mapping(uint256 => Proposal) public proposals;
    mapping(uint256 => mapping(address => bool)) public proposalVotes;

    // =========================================================================
    //                                 EVENTS
    // =========================================================================

    event MemberAdded(address indexed member);
    event MemberRemoved(address indexed member);
    event ProposalCreated(uint256 indexed id, address indexed creator, address indexed recipient, uint256 amount, uint256 deadline);
    event Voted(uint256 indexed proposalId, address indexed voter, bool support);
    event ProposalExecuted(uint256 indexed proposalId);
    event ProposalStateUpdated(uint256 indexed proposalId, ProposalState newState);

    // =========================================================================
    //                                MODIFIERS
    // =========================================================================

    modifier onlyMember() {
        require(isMember[msg.sender], "SafeClub: Caller is not a member");
        _;
    }

    // =========================================================================
    //                                CONSTRUCTOR
    // =========================================================================

    constructor(uint256 _requiredVotes) Ownable(msg.sender) {
        // The contract deployer is the owner (from Ownable) and the first member
        requiredVotes = _requiredVotes;
        _addMember(msg.sender);
    }

    // =========================================================================
    //                             MEMBER MANAGEMENT
    // =========================================================================

    function _addMember(address _member) internal {
        require(_member != address(0), "SafeClub: Invalid address");
        if (!isMember[_member]) {
            isMember[_member] = true;
            members.push(_member);
            emit MemberAdded(_member);
        }
    }

    function addMember(address _member) public onlyOwner {
        _addMember(_member);
    }

    function removeMember(address _member) public onlyOwner {
        require(_member != owner(), "SafeClub: Cannot remove the owner");
        require(isMember[_member], "SafeClub: Address is not a member");

        isMember[_member] = false;
        // Simple removal by swapping with the last element and popping
        for (uint i = 0; i < members.length; i++) {
            if (members[i] == _member) {
                members[i] = members[members.length - 1];
                members.pop();
                break;
            }
        }
        emit MemberRemoved(_member);
    }

    function getMembers() public view returns (address[] memory) {
        return members;
    }

    // =========================================================================
    //                                  VAULT
    // =========================================================================

    // Function to receive ETH
    receive() external payable {
        // No extra logic needed, ETH is automatically added to the contract balance
    }

    function getBalance() public view returns (uint256) {
        return address(this).balance;
    }

    // =========================================================================
    //                                PROPOSALS
    // =========================================================================

    function createProposal(address payable _recipient, uint256 _amount, string memory _description) public onlyMember returns (uint256) {
        require(_amount > 0, "SafeClub: Proposal amount must be greater than zero");
        require(_recipient != address(0), "SafeClub: Invalid recipient address");
        require(_amount <= getBalance(), "SafeClub: Insufficient contract balance for proposal");

        uint256 proposalId = nextProposalId++;
        uint256 deadline = block.timestamp + proposalDuration;
        proposals[proposalId] = Proposal({
            id: proposalId,
            recipient: _recipient,
            amount: _amount,
            description: _description,
            deadline: deadline,
            votesFor: 0,
            votesAgainst: 0,
            state: ProposalState.Pending
        });
        return proposalId;
    }

    function getProposalState(uint256 _proposalId) public view returns (ProposalState) {
        Proposal storage proposal = proposals[_proposalId];
        require(proposal.id == _proposalId, "SafeClub: Proposal does not exist");

        if (proposal.state == ProposalState.Executed || proposal.state == ProposalState.Rejected) {
            return proposal.state;
        }

        if (block.timestamp > proposal.deadline) {
            return ProposalState.Expired;
        }

        if (proposal.votesFor >= requiredVotes) {
            return ProposalState.Accepted;
        }

        return ProposalState.Pending;
    }

    function vote(uint256 _proposalId, bool _support) public onlyMember {
        Proposal storage proposal = proposals[_proposalId];
        require(proposal.id == _proposalId, "SafeClub: Proposal does not exist");
        require(proposal.state == ProposalState.Pending, "SafeClub: Proposal is not in Pending state");
        require(block.timestamp <= proposal.deadline, "SafeClub: Proposal has expired");
        require(!proposalVotes[_proposalId][msg.sender], "SafeClub: Member has already voted");

        proposalVotes[_proposalId][msg.sender] = true;

        if (_support) {
            proposal.votesFor++;
        } else {
            proposal.votesAgainst++;
        }

        // Check if the proposal is accepted immediately after the vote
        if (proposal.votesFor >= requiredVotes) {
            proposal.state = ProposalState.Accepted;
            emit ProposalStateUpdated(_proposalId, ProposalState.Accepted);
        }

        emit Voted(_proposalId, msg.sender, _support);
    }

    function executeProposal(uint256 _proposalId) public nonReentrant {
        Proposal storage proposal = proposals[_proposalId];
        require(proposal.id == _proposalId, "SafeClub: Proposal does not exist");
        require(proposal.state != ProposalState.Executed, "SafeClub: Proposal already executed");
        require(proposal.state != ProposalState.Rejected, "SafeClub: Proposal rejected");
        require(proposal.state != ProposalState.Expired, "SafeClub: Proposal expired");

        // Re-check acceptance criteria
        if (proposal.votesFor < requiredVotes) {
            // Check if the deadline has passed and it's not accepted
            if (block.timestamp > proposal.deadline) {
                proposal.state = ProposalState.Expired;
                emit ProposalStateUpdated(_proposalId, ProposalState.Expired);
                revert("SafeClub: Proposal not accepted and has expired");
            } else {
                revert("SafeClub: Proposal has not reached the required number of votes");
            }
        }

        // Final checks before execution
        require(proposal.amount > 0, "SafeClub: Invalid amount");
        require(proposal.amount <= address(this).balance, "SafeClub: Insufficient balance for execution");

        // Mark as executed before the transfer to prevent reentrancy (although nonReentrant is used)
        proposal.state = ProposalState.Executed;
        emit ProposalStateUpdated(_proposalId, ProposalState.Executed);

        // Secure transfer using call
        (bool success, ) = proposal.recipient.call{value: proposal.amount}("");
        require(success, "SafeClub: ETH transfer failed");

        emit ProposalExecuted(_proposalId);
    }

    // =========================================================================
    //                                UTILITIES
    // =========================================================================

    function setRequiredVotes(uint256 _requiredVotes) public onlyOwner {
        requiredVotes = _requiredVotes;
    }

    function setProposalDuration(uint256 _duration) public onlyOwner {
        proposalDuration = _duration;
    }
}
