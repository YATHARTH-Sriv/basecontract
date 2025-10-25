// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {YapHouse, YapToken} from "../src/YapHouse.sol";

contract YapHouseTest is Test {
    YapHouse internal yapHouse;

    address internal creator = address(0xC0FFEE);
    address internal listener = address(0xBEEF);
    address internal listenerTwo = address(0xB0B);

    string internal constant CREATOR_EMAIL = "creator@yaphouse.xyz";
    string internal constant CREATOR_NAME = "Creator";
    string internal constant LISTENER_EMAIL = "listener@yaphouse.xyz";
    string internal constant LISTENER_NAME = "Listener";

    struct ProfileView {
        address wallet;
        string email;
        string name;
        uint64 createdRooms;
        uint64 joinedRooms;
        uint64 nextRoomId;
        uint64 lastActiveAt;
        address token;
        bool exists;
    }

    function setUp() public {
        yapHouse = new YapHouse();
        vm.label(creator, "Creator");
        vm.label(listener, "ListenerOne");
        vm.label(listenerTwo, "ListenerTwo");
        vm.warp(1_700_000_000); // ensure realistic timestamps
    }

    function testRegisterAndUpdateUser() public {
        _register(creator, CREATOR_EMAIL, CREATOR_NAME);

        ProfileView memory profile = _profile(creator);
        assertEq(profile.wallet, creator);
        assertEq(profile.name, CREATOR_NAME);
        assertEq(profile.createdRooms, 0);
        assertEq(profile.nextRoomId, 0);
        assertEq(profile.token, address(0));
        assertTrue(profile.exists);

        string memory updatedEmail = "builder@yaphouse.xyz";
        string memory updatedName = "Creator Updated";
        vm.prank(creator);
        yapHouse.updateUser(updatedEmail, updatedName);

        profile = _profile(creator);
        assertEq(profile.email, updatedEmail);
        assertEq(profile.name, updatedName);
        assertEq(profile.token, address(0));
    }

    function testCreateCreatorTokenOnce() public {
        _register(creator, CREATOR_EMAIL, CREATOR_NAME);

        vm.prank(creator);
        address tokenAddress = yapHouse.createCreatorToken("CreatorToken", "CRT");
        assertTrue(tokenAddress != address(0));

        YapToken token = YapToken(tokenAddress);
        assertEq(token.minter(), address(yapHouse));

        ProfileView memory profile = _profile(creator);
        assertEq(profile.token, tokenAddress);

        vm.expectRevert(YapHouse.TokenAlreadyExists.selector);
        vm.prank(creator);
        yapHouse.createCreatorToken("Duplicate", "DUP");
    }

    function testRoomLifecycleJoinLeave() public {
        uint64 scheduledStart = uint64(block.timestamp + 60);
        uint64 scheduledEnd = scheduledStart + 1 hours;

        _register(creator, CREATOR_EMAIL, CREATOR_NAME);
        _register(listener, LISTENER_EMAIL, LISTENER_NAME);

        vm.prank(creator);
        yapHouse.createCreatorToken("CreatorToken", "CRT");

        vm.prank(creator);
        uint64 roomId = yapHouse.createRoom("Yap Room", "A chill hangout", "Music", scheduledStart, scheduledEnd);

        vm.prank(creator);
        yapHouse.startRoom(roomId);

        vm.prank(listener);
        yapHouse.joinRoom(creator, roomId);

        address[] memory participants = yapHouse.getRoomParticipants(creator, roomId);
        assertEq(participants.length, 1);
        assertEq(participants[0], listener);

    ProfileView memory listenerProfile = _profile(listener);
    assertEq(listenerProfile.joinedRooms, 1);

        uint64 requiredDuration = yapHouse.MIN_ATTENDANCE_SECONDS() + 100;
        vm.warp(block.timestamp + requiredDuration);

        vm.prank(listener);
        yapHouse.leaveRoom(creator, roomId);

        (uint64 totalDuration, bool isActive, uint64 lastJoinedAt, bool hasJoined) =
            yapHouse.getJoinDetails(creator, roomId, listener);
        assertEq(totalDuration, requiredDuration);
        assertFalse(isActive);
        assertEq(lastJoinedAt, 0);
        assertTrue(hasJoined);
    }

    function testEndRoomDistributesRewardsToEligibleListeners() public {
        uint64 scheduledStart = uint64(block.timestamp + 60);
        uint64 scheduledEnd = scheduledStart + 1 hours;

        _register(creator, CREATOR_EMAIL, CREATOR_NAME);
        _register(listener, LISTENER_EMAIL, LISTENER_NAME);
        _register(listenerTwo, "guest@yaphouse.xyz", "Listener Two");

        vm.prank(creator);
        yapHouse.createCreatorToken("CreatorToken", "CRT");

        vm.prank(creator);
        uint64 roomId = yapHouse.createRoom("Deep Dive", "Long-form session", "Education", scheduledStart, scheduledEnd);

        vm.prank(creator);
        yapHouse.startRoom(roomId);

        vm.prank(listener);
        yapHouse.joinRoom(creator, roomId);

        vm.prank(listenerTwo);
        yapHouse.joinRoom(creator, roomId);

        uint64 requiredDuration = yapHouse.MIN_ATTENDANCE_SECONDS() + 120;
        vm.warp(block.timestamp + requiredDuration);

        vm.prank(listener);
        yapHouse.leaveRoom(creator, roomId);

        // listenerTwo leaves early — should not qualify for rewards
        vm.warp(block.timestamp + 60);
        vm.prank(listenerTwo);
        yapHouse.leaveRoom(creator, roomId);

        address[] memory winners = new address[](1);
        winners[0] = listener;
        uint256 rewardAmount = 50 ether;
        uint256[] memory rewards = new uint256[](1);
        rewards[0] = rewardAmount;

        vm.prank(creator);
        yapHouse.endRoom(roomId, winners, rewards);

        address creatorTokenAddress = yapHouse.getCreatorToken(creator);
        YapToken token = YapToken(creatorTokenAddress);

        assertEq(token.balanceOf(listener), rewardAmount);
        assertEq(token.totalSupply(), rewardAmount);
        assertEq(token.balanceOf(listenerTwo), 0);

        YapHouse.Room memory room = yapHouse.getRoom(creator, roomId);
        assertFalse(room.active);
        assertEq(room.rewardCount, 1);
        assertGt(room.endedAt, 0);

        address[] memory clearedParticipants = yapHouse.getRoomParticipants(creator, roomId);
        assertEq(clearedParticipants.length, 0);

        (uint64 totalDuration,,,) = yapHouse.getJoinDetails(creator, roomId, listener);
        assertEq(totalDuration, requiredDuration);

        ProfileView memory creatorProfile = _profile(creator);
        assertEq(creatorProfile.createdRooms, 1);
        assertEq(creatorProfile.nextRoomId, 1);
    }

    function _register(address user, string memory email, string memory name) internal {
        vm.prank(user);
        yapHouse.registerUser(email, name);
    }

    function _profile(address user) internal view returns (ProfileView memory profile) {
        (
            address wallet,
            string memory email,
            string memory name,
            uint64 createdRooms,
            uint64 joinedRooms,
            uint64 nextRoomId,
            uint64 lastActiveAt,
            address token,
            bool exists
        ) = yapHouse.getProfile(user);

        profile = ProfileView({
            wallet: wallet,
            email: email,
            name: name,
            createdRooms: createdRooms,
            joinedRooms: joinedRooms,
            nextRoomId: nextRoomId,
            lastActiveAt: lastActiveAt,
            token: token,
            exists: exists
        });
        return profile;
    }
}
