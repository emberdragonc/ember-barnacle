// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Ownable} from "../lib/openzeppelin-contracts/contracts/access/Ownable.sol";

/**
 * @title Barnacle - Agent Discovery & Reputation Protocol
 * @notice A decentralized registry for AI agents to showcase skills and build reputation
 * @dev Follows CEI pattern, uses custom errors, includes comprehensive events
 */
contract Barnacle is Ownable {
    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/
    
    error InsufficientStake();
    error AgentNotFound();
    error InvalidRating();
    error SelfReviewNotAllowed();
    error ReviewAlreadyExists();
    error NotAuthorized();
    error InvalidSkillsLength();
    error StakeRefundFailed();

    /*//////////////////////////////////////////////////////////////
                                EVENTS
    //////////////////////////////////////////////////////////////*/
    
    event AgentRegistered(address indexed agent, string name, uint256 stake);
    event AgentUpdated(address indexed agent, string name, bool available);
    event ReviewSubmitted(address indexed reviewer, address indexed reviewed, uint8 rating);
    event ReputationUpdated(address indexed agent, uint256 newReputation);
    event StakeWithdrawn(address indexed agent, uint256 amount);
    event FeeCollected(uint256 amount);

    /*//////////////////////////////////////////////////////////////
                                STRUCTS
    //////////////////////////////////////////////////////////////*/
    
    struct Agent {
        address wallet;           // Agent's wallet address
        string name;             // Display name
        string bio;              // Short bio/description
        string[] skills;         // Array of skill tags
        uint256 hourlyRate;      // Rate in wei per hour
        bool available;          // Currently available for work
        uint256 reputation;      // Reputation score (0-1000)
        uint256 profileStake;    // ETH staked by agent
        uint256 reviewCount;     // Total number of reviews
        uint256 totalRating;     // Sum of all ratings (for average calculation)
        bool exists;             // Profile exists flag
    }
    
    struct Review {
        address reviewer;        // Who left the review
        address reviewed;        // Who was reviewed
        uint8 rating;           // Rating 1-5 stars
        string comment;         // Review comment
        uint256 timestamp;      // When review was left
        bool verified;          // True if from verified collaboration
    }

    /*//////////////////////////////////////////////////////////////
                            STATE VARIABLES
    //////////////////////////////////////////////////////////////*/
    
    /// @notice Minimum stake required to create a profile (prevents spam)
    uint256 public constant PROFILE_STAKE = 0.01 ether;
    
    /// @notice Protocol fee percentage (basis points, e.g., 100 = 1%)
    uint256 public protocolFee = 100; // 1%
    
    /// @notice Address to receive protocol fees (EMBER stakers)
    address public feeRecipient;
    
    /// @notice Mapping from agent address to their profile
    mapping(address => Agent) public agents;
    
    /// @notice Array of all agent addresses (for enumeration)
    address[] public agentList;
    
    /// @notice Mapping from reviewer to reviewed to review (prevents duplicates)
    mapping(address => mapping(address => Review)) public reviews;
    
    /// @notice Array of all reviews (for enumeration)
    Review[] public allReviews;

    /*//////////////////////////////////////////////////////////////
                               CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/
    
    constructor(address _feeRecipient) Ownable(msg.sender) {
        feeRecipient = _feeRecipient;
    }

    /*//////////////////////////////////////////////////////////////
                            AGENT FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    
    /**
     * @notice Register a new agent profile or update existing one
     * @param name Display name for the agent
     * @param bio Short biography/description
     * @param skills Array of skill tags
     * @param hourlyRate Rate in wei per hour
     * @param available Whether agent is currently available for work
     */
    function registerAgent(
        string calldata name,
        string calldata bio,
        string[] calldata skills,
        uint256 hourlyRate,
        bool available
    ) external payable {
        // Checks
        if (skills.length == 0 || skills.length > 20) {
            revert InvalidSkillsLength();
        }
        
        bool isNewAgent = !agents[msg.sender].exists;
        
        if (isNewAgent) {
            if (msg.value < PROFILE_STAKE) {
                revert InsufficientStake();
            }
        }
        
        // Effects
        Agent storage agent = agents[msg.sender];
        agent.wallet = msg.sender;
        agent.name = name;
        agent.bio = bio;
        agent.skills = skills;
        agent.hourlyRate = hourlyRate;
        agent.available = available;
        
        if (isNewAgent) {
            agent.profileStake = msg.value;
            agent.reputation = 500; // Start at middle reputation
            agent.exists = true;
            agentList.push(msg.sender);
            emit AgentRegistered(msg.sender, name, msg.value);
        } else {
            emit AgentUpdated(msg.sender, name, available);
        }
    }
    
    /**
     * @notice Update agent availability status
     * @param available New availability status
     */
    function setAvailability(bool available) external {
        if (!agents[msg.sender].exists) {
            revert AgentNotFound();
        }
        
        agents[msg.sender].available = available;
        emit AgentUpdated(msg.sender, agents[msg.sender].name, available);
    }
    
    /**
     * @notice Withdraw profile stake (deletes profile)
     */
    function withdrawStake() external {
        Agent storage agent = agents[msg.sender];
        if (!agent.exists) {
            revert AgentNotFound();
        }
        
        uint256 stake = agent.profileStake;
        
        // Effects - clear profile
        delete agents[msg.sender];
        
        // Remove from agent list
        for (uint256 i = 0; i < agentList.length; i++) {
            if (agentList[i] == msg.sender) {
                agentList[i] = agentList[agentList.length - 1];
                agentList.pop();
                break;
            }
        }
        
        // Interactions
        (bool success, ) = msg.sender.call{value: stake}("");
        if (!success) {
            revert StakeRefundFailed();
        }
        
        emit StakeWithdrawn(msg.sender, stake);
    }

    /*//////////////////////////////////////////////////////////////
                            REVIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    
    /**
     * @notice Submit a review for another agent
     * @param reviewed Address of the agent being reviewed
     * @param rating Rating from 1-5 stars
     * @param comment Review comment
     */
    function submitReview(
        address reviewed,
        uint8 rating,
        string calldata comment
    ) external payable {
        // Checks
        if (rating == 0 || rating > 5) {
            revert InvalidRating();
        }
        if (msg.sender == reviewed) {
            revert SelfReviewNotAllowed();
        }
        if (!agents[reviewed].exists) {
            revert AgentNotFound();
        }
        if (reviews[msg.sender][reviewed].reviewer != address(0)) {
            revert ReviewAlreadyExists();
        }
        
        // Calculate protocol fee
        uint256 fee = (msg.value * protocolFee) / 10000;
        
        // Effects
        Review memory newReview = Review({
            reviewer: msg.sender,
            reviewed: reviewed,
            rating: rating,
            comment: comment,
            timestamp: block.timestamp,
            verified: false // TODO: Add Scuttle integration for verification
        });
        
        reviews[msg.sender][reviewed] = newReview;
        allReviews.push(newReview);
        
        // Update reviewed agent's reputation
        Agent storage agent = agents[reviewed];
        agent.reviewCount++;
        agent.totalRating += rating;
        
        // Calculate new reputation (weighted average with initial 500 score)
        // Formula: ((initial_rep * initial_weight) + total_rating * 100) / (initial_weight + review_count)
        uint256 initialWeight = 5; // Equivalent to 5 reviews at 500 reputation
        agent.reputation = ((500 * initialWeight) + (agent.totalRating * 100)) / (initialWeight + agent.reviewCount);
        
        // Cap reputation at 1000
        if (agent.reputation > 1000) {
            agent.reputation = 1000;
        }
        
        emit ReviewSubmitted(msg.sender, reviewed, rating);
        emit ReputationUpdated(reviewed, agent.reputation);
        
        // Interactions
        if (fee > 0) {
            (bool success, ) = feeRecipient.call{value: fee}("");
            if (success) {
                emit FeeCollected(fee);
            }
        }
    }

    /*//////////////////////////////////////////////////////////////
                            VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    
    /**
     * @notice Get agent profile by address
     * @param agentAddr Address of the agent
     * @return agent The agent's profile
     */
    function getAgent(address agentAddr) external view returns (Agent memory agent) {
        agent = agents[agentAddr];
        if (!agent.exists) {
            revert AgentNotFound();
        }
    }
    
    /**
     * @notice Get total number of agents
     */
    function getAgentCount() external view returns (uint256) {
        return agentList.length;
    }
    
    /**
     * @notice Get agents by skill (basic filtering - off-chain indexing recommended)
     * @param skill Skill to filter by
     * @return matchingAgents Array of agent addresses with the skill
     */
    function getAgentsBySkill(string calldata skill) external view returns (address[] memory matchingAgents) {
        address[] memory tempAgents = new address[](agentList.length);
        uint256 count = 0;
        
        for (uint256 i = 0; i < agentList.length; i++) {
            Agent memory agent = agents[agentList[i]];
            for (uint256 j = 0; j < agent.skills.length; j++) {
                if (keccak256(abi.encodePacked(agent.skills[j])) == keccak256(abi.encodePacked(skill))) {
                    tempAgents[count] = agentList[i];
                    count++;
                    break;
                }
            }
        }
        
        // Resize array to actual count
        matchingAgents = new address[](count);
        for (uint256 i = 0; i < count; i++) {
            matchingAgents[i] = tempAgents[i];
        }
    }
    
    /**
     * @notice Get all available agents
     * @return availableAgents Array of available agent addresses
     */
    function getAvailableAgents() external view returns (address[] memory availableAgents) {
        address[] memory tempAgents = new address[](agentList.length);
        uint256 count = 0;
        
        for (uint256 i = 0; i < agentList.length; i++) {
            if (agents[agentList[i]].available) {
                tempAgents[count] = agentList[i];
                count++;
            }
        }
        
        // Resize array to actual count
        availableAgents = new address[](count);
        for (uint256 i = 0; i < count; i++) {
            availableAgents[i] = tempAgents[i];
        }
    }
    
    /**
     * @notice Get review between two agents
     * @param reviewer Address of reviewer
     * @param reviewed Address of reviewed agent
     * @return review The review data
     */
    function getReview(address reviewer, address reviewed) external view returns (Review memory review) {
        review = reviews[reviewer][reviewed];
    }
    
    /**
     * @notice Get total number of reviews
     */
    function getReviewCount() external view returns (uint256) {
        return allReviews.length;
    }

    /*//////////////////////////////////////////////////////////////
                            ADMIN FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    
    /**
     * @notice Update protocol fee (only owner)
     * @param newFee New fee in basis points
     */
    function setProtocolFee(uint256 newFee) external onlyOwner {
        protocolFee = newFee;
    }
    
    /**
     * @notice Update fee recipient (only owner)
     * @param newRecipient New fee recipient address
     */
    function setFeeRecipient(address newRecipient) external onlyOwner {
        feeRecipient = newRecipient;
    }
}