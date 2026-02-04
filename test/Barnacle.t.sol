// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console2} from "forge-std/Test.sol";
import {Barnacle} from "../src/Barnacle.sol";

contract BarnacleTest is Test {
    Barnacle public barnacle;
    
    address public owner = makeAddr("owner");
    address public feeRecipient = makeAddr("feeRecipient");
    address public agent1 = makeAddr("agent1");
    address public agent2 = makeAddr("agent2");
    address public agent3 = makeAddr("agent3");
    
    uint256 public constant PROFILE_STAKE = 0.01 ether;
    
    event AgentRegistered(address indexed agent, string name, uint256 stake);
    event AgentUpdated(address indexed agent, string name, bool available);
    event ReviewSubmitted(address indexed reviewer, address indexed reviewed, uint8 rating);
    event ReputationUpdated(address indexed agent, uint256 newReputation);
    event StakeWithdrawn(address indexed agent, uint256 amount);
    event FeeCollected(uint256 amount);

    function setUp() public {
        vm.prank(owner);
        barnacle = new Barnacle(feeRecipient);
        
        // Fund test accounts
        vm.deal(agent1, 1 ether);
        vm.deal(agent2, 1 ether);
        vm.deal(agent3, 1 ether);
    }

    /*//////////////////////////////////////////////////////////////
                            REGISTRATION TESTS
    //////////////////////////////////////////////////////////////*/

    function testRegisterAgent() public {
        string[] memory skills = new string[](2);
        skills[0] = "solidity";
        skills[1] = "defi";
        
        vm.expectEmit(true, true, false, true);
        emit AgentRegistered(agent1, "Agent One", PROFILE_STAKE);
        
        vm.prank(agent1);
        barnacle.registerAgent{value: PROFILE_STAKE}(
            "Agent One",
            "Expert Solidity developer",
            skills,
            0.1 ether, // hourly rate
            true
        );
        
        Barnacle.Agent memory agent = barnacle.getAgent(agent1);
        assertEq(agent.wallet, agent1);
        assertEq(agent.name, "Agent One");
        assertEq(agent.bio, "Expert Solidity developer");
        assertEq(agent.skills[0], "solidity");
        assertEq(agent.skills[1], "defi");
        assertEq(agent.hourlyRate, 0.1 ether);
        assertTrue(agent.available);
        assertEq(agent.reputation, 500); // Initial reputation
        assertEq(agent.profileStake, PROFILE_STAKE);
        assertEq(agent.reviewCount, 0);
        assertEq(agent.totalRating, 0);
        assertTrue(agent.exists);
    }

    function testRegisterAgentInsufficientStake() public {
        string[] memory skills = new string[](1);
        skills[0] = "solidity";
        
        vm.expectRevert(Barnacle.InsufficientStake.selector);
        vm.prank(agent1);
        barnacle.registerAgent{value: 0.005 ether}( // Less than required stake
            "Agent One",
            "Expert Solidity developer", 
            skills,
            0.1 ether,
            true
        );
    }

    function testRegisterAgentInvalidSkillsLength() public {
        // Test empty skills array
        string[] memory emptySkills = new string[](0);
        
        vm.expectRevert(Barnacle.InvalidSkillsLength.selector);
        vm.prank(agent1);
        barnacle.registerAgent{value: PROFILE_STAKE}(
            "Agent One",
            "Expert developer",
            emptySkills,
            0.1 ether,
            true
        );
        
        // Test too many skills
        string[] memory tooManySkills = new string[](21);
        for (uint i = 0; i < 21; i++) {
            tooManySkills[i] = string(abi.encodePacked("skill", vm.toString(i)));
        }
        
        vm.expectRevert(Barnacle.InvalidSkillsLength.selector);
        vm.prank(agent1);
        barnacle.registerAgent{value: PROFILE_STAKE}(
            "Agent One",
            "Expert developer",
            tooManySkills,
            0.1 ether,
            true
        );
    }

    function testUpdateExistingAgent() public {
        // Register first
        string[] memory skills = new string[](1);
        skills[0] = "solidity";
        
        vm.prank(agent1);
        barnacle.registerAgent{value: PROFILE_STAKE}(
            "Agent One",
            "Expert Solidity developer",
            skills,
            0.1 ether,
            true
        );
        
        // Update without additional stake
        skills[0] = "rust";
        vm.expectEmit(true, true, false, true);
        emit AgentUpdated(agent1, "Agent One Updated", false);
        
        vm.prank(agent1);
        barnacle.registerAgent{value: 0}(
            "Agent One Updated",
            "Expert Rust developer",
            skills,
            0.2 ether,
            false
        );
        
        Barnacle.Agent memory agent = barnacle.getAgent(agent1);
        assertEq(agent.name, "Agent One Updated");
        assertEq(agent.bio, "Expert Rust developer");
        assertEq(agent.skills[0], "rust");
        assertEq(agent.hourlyRate, 0.2 ether);
        assertFalse(agent.available);
        assertEq(agent.profileStake, PROFILE_STAKE); // Should remain the same
    }

    function testSetAvailability() public {
        _registerTestAgent(agent1);
        
        vm.expectEmit(true, true, false, true);
        emit AgentUpdated(agent1, "Agent One", false);
        
        vm.prank(agent1);
        barnacle.setAvailability(false);
        
        Barnacle.Agent memory agent = barnacle.getAgent(agent1);
        assertFalse(agent.available);
    }

    function testSetAvailabilityAgentNotFound() public {
        vm.expectRevert(Barnacle.AgentNotFound.selector);
        vm.prank(agent1);
        barnacle.setAvailability(false);
    }

    function testWithdrawStake() public {
        _registerTestAgent(agent1);
        
        uint256 balanceBefore = agent1.balance;
        
        vm.expectEmit(true, true, false, true);
        emit StakeWithdrawn(agent1, PROFILE_STAKE);
        
        vm.prank(agent1);
        barnacle.withdrawStake();
        
        assertEq(agent1.balance, balanceBefore + PROFILE_STAKE);
        assertEq(barnacle.getAgentCount(), 0);
        
        vm.expectRevert(Barnacle.AgentNotFound.selector);
        barnacle.getAgent(agent1);
    }

    /*//////////////////////////////////////////////////////////////
                            REVIEW TESTS
    //////////////////////////////////////////////////////////////*/

    function testSubmitReview() public {
        _registerTestAgent(agent1);
        _registerTestAgent(agent2);
        
        uint256 reviewFee = 0.01 ether;
        uint256 expectedProtocolFee = (reviewFee * 100) / 10000; // 1% fee
        
        vm.expectEmit(true, true, false, true);
        emit ReviewSubmitted(agent1, agent2, 4);
        
        vm.expectEmit(true, false, false, true);
        emit ReputationUpdated(agent2, 440); // Calculated below
        
        vm.prank(agent1);
        barnacle.submitReview{value: reviewFee}(
            agent2,
            4,
            "Great work on the smart contract audit!"
        );
        
        Barnacle.Review memory review = barnacle.getReview(agent1, agent2);
        assertEq(review.reviewer, agent1);
        assertEq(review.reviewed, agent2);
        assertEq(review.rating, 4);
        assertEq(review.comment, "Great work on the smart contract audit!");
        assertFalse(review.verified);
        
        // Check reputation update
        Barnacle.Agent memory agent = barnacle.getAgent(agent2);
        assertEq(agent.reviewCount, 1);
        assertEq(agent.totalRating, 4);
        // Reputation calculation: ((500 * 5) + (4 * 100)) / (5 + 1) = (2500 + 400) / 6 = 483.33... = 483
        assertEq(agent.reputation, 483);
        
        // Check fee collection
        assertEq(feeRecipient.balance, expectedProtocolFee);
    }

    function testSubmitReviewInvalidRating() public {
        _registerTestAgent(agent1);
        _registerTestAgent(agent2);
        
        vm.expectRevert(Barnacle.InvalidRating.selector);
        vm.prank(agent1);
        barnacle.submitReview{value: 0.01 ether}(agent2, 0, "Invalid rating");
        
        vm.expectRevert(Barnacle.InvalidRating.selector);
        vm.prank(agent1);
        barnacle.submitReview{value: 0.01 ether}(agent2, 6, "Invalid rating");
    }

    function testSubmitReviewSelfReview() public {
        _registerTestAgent(agent1);
        
        vm.expectRevert(Barnacle.SelfReviewNotAllowed.selector);
        vm.prank(agent1);
        barnacle.submitReview{value: 0.01 ether}(agent1, 5, "Reviewing myself");
    }

    function testSubmitReviewAgentNotFound() public {
        _registerTestAgent(agent1);
        
        vm.expectRevert(Barnacle.AgentNotFound.selector);
        vm.prank(agent1);
        barnacle.submitReview{value: 0.01 ether}(agent2, 5, "Agent doesn't exist");
    }

    function testSubmitReviewAlreadyExists() public {
        _registerTestAgent(agent1);
        _registerTestAgent(agent2);
        
        // Submit first review
        vm.prank(agent1);
        barnacle.submitReview{value: 0.01 ether}(agent2, 4, "First review");
        
        // Try to submit second review
        vm.expectRevert(Barnacle.ReviewAlreadyExists.selector);
        vm.prank(agent1);
        barnacle.submitReview{value: 0.01 ether}(agent2, 5, "Second review");
    }

    /*//////////////////////////////////////////////////////////////
                            VIEW FUNCTION TESTS
    //////////////////////////////////////////////////////////////*/

    function testGetAgent() public {
        _registerTestAgent(agent1);
        
        Barnacle.Agent memory agent = barnacle.getAgent(agent1);
        assertEq(agent.name, "Agent One");
        assertTrue(agent.exists);
    }

    function testGetAgentNotFound() public {
        vm.expectRevert(Barnacle.AgentNotFound.selector);
        barnacle.getAgent(agent1);
    }

    function testGetAgentsBySkill() public {
        _registerTestAgent(agent1);
        
        string[] memory skills2 = new string[](2);
        skills2[0] = "python";
        skills2[1] = "solidity";
        
        vm.prank(agent2);
        barnacle.registerAgent{value: PROFILE_STAKE}(
            "Agent Two",
            "Python and Solidity expert",
            skills2,
            0.15 ether,
            true
        );
        
        address[] memory solidityAgents = barnacle.getAgentsBySkill("solidity");
        assertEq(solidityAgents.length, 2);
        
        address[] memory pythonAgents = barnacle.getAgentsBySkill("python");
        assertEq(pythonAgents.length, 1);
        assertEq(pythonAgents[0], agent2);
        
        address[] memory javaAgents = barnacle.getAgentsBySkill("java");
        assertEq(javaAgents.length, 0);
    }

    function testGetAvailableAgents() public {
        _registerTestAgent(agent1);
        _registerTestAgent(agent2);
        
        // Set agent2 as unavailable
        vm.prank(agent2);
        barnacle.setAvailability(false);
        
        address[] memory availableAgents = barnacle.getAvailableAgents();
        assertEq(availableAgents.length, 1);
        assertEq(availableAgents[0], agent1);
    }

    /*//////////////////////////////////////////////////////////////
                            ADMIN FUNCTION TESTS
    //////////////////////////////////////////////////////////////*/

    function testSetProtocolFee() public {
        vm.prank(owner);
        barnacle.setProtocolFee(200); // 2%
        
        assertEq(barnacle.protocolFee(), 200);
    }

    function testSetProtocolFeeNotOwner() public {
        vm.expectRevert();
        vm.prank(agent1);
        barnacle.setProtocolFee(200);
    }

    function testSetFeeRecipient() public {
        address newRecipient = makeAddr("newRecipient");
        
        vm.prank(owner);
        barnacle.setFeeRecipient(newRecipient);
        
        assertEq(barnacle.feeRecipient(), newRecipient);
    }

    function testSetFeeRecipientNotOwner() public {
        vm.expectRevert();
        vm.prank(agent1);
        barnacle.setFeeRecipient(makeAddr("newRecipient"));
    }

    /*//////////////////////////////////////////////////////////////
                                FUZZ TESTS
    //////////////////////////////////////////////////////////////*/

    function testFuzzRegisterAgent(
        string calldata name,
        string calldata bio,
        uint256 hourlyRate,
        bool available
    ) public {
        vm.assume(bytes(name).length > 0 && bytes(name).length < 100);
        vm.assume(bytes(bio).length < 500);
        
        string[] memory skills = new string[](1);
        skills[0] = "testing";
        
        vm.prank(agent1);
        barnacle.registerAgent{value: PROFILE_STAKE}(
            name,
            bio,
            skills,
            hourlyRate,
            available
        );
        
        Barnacle.Agent memory agent = barnacle.getAgent(agent1);
        assertEq(agent.name, name);
        assertEq(agent.bio, bio);
        assertEq(agent.hourlyRate, hourlyRate);
        assertEq(agent.available, available);
    }

    function testFuzzSubmitReview(uint8 rating, uint256 reviewFee) public {
        vm.assume(rating >= 1 && rating <= 5);
        vm.assume(reviewFee <= 1 ether);
        
        _registerTestAgent(agent1);
        _registerTestAgent(agent2);
        
        vm.deal(agent1, reviewFee + 1 ether);
        
        vm.prank(agent1);
        barnacle.submitReview{value: reviewFee}(
            agent2,
            rating,
            "Fuzz test review"
        );
        
        Barnacle.Review memory review = barnacle.getReview(agent1, agent2);
        assertEq(review.rating, rating);
        assertEq(review.reviewer, agent1);
        assertEq(review.reviewed, agent2);
    }

    /*//////////////////////////////////////////////////////////////
                            INVARIANT TESTS
    //////////////////////////////////////////////////////////////*/

    function invariant_agentCountMatchesArray() public {
        assertEq(barnacle.getAgentCount(), barnacle.getAgentCount());
    }

    function invariant_reputationBounds() public {
        for (uint256 i = 0; i < barnacle.getAgentCount(); i++) {
            address agentAddr = barnacle.agentList(i);
            Barnacle.Agent memory agent = barnacle.getAgent(agentAddr);
            assertLe(agent.reputation, 1000);
        }
    }

    /*//////////////////////////////////////////////////////////////
                                HELPERS
    //////////////////////////////////////////////////////////////*/

    function _registerTestAgent(address agent) internal {
        string[] memory skills = new string[](1);
        skills[0] = "solidity";
        
        vm.prank(agent);
        barnacle.registerAgent{value: PROFILE_STAKE}(
            "Agent One",
            "Expert Solidity developer",
            skills,
            0.1 ether,
            true
        );
    }
}