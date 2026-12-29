import Foundation
import Testing
import Silicord

@Suite
struct DiscordChannelModelTests {
    @Test func guildTextPreservesChannelMetadataAndOverwriteTargets() throws {
        let channel = try decode("""
            {"id":"42","type":0,"guild_id":"10","name":"general","topic":"chat",
            "position":0,"nsfw":false,"parent_id":"11","last_message_id":"99",
            "last_pin_timestamp":"2026-12-29T13:14:15.123456+00:00","rate_limit_per_user":0,
            "default_auto_archive_duration":1440,"default_thread_rate_limit_per_user":12,
            "flags":9223372036856872960,"permissions":"18446744073709551617","app_permissions":"3",
            "permission_overwrites":[
              {"id":"18446744073709551615","type":0,"allow":"00018446744073709551617","deny":"0"},
              {"id":"13","type":1,"allow":"0","deny":"340282366920938463463374607431768211456"},
              {"id":"14","type":71,"allow":"1","deny":"0"}
            ]}
            """)
        #expect(channel.id == ChannelID(rawValue: 42))
        #expect(channel.type == 0 && channel.kind == .guildText)
        #expect(channel.guildID == GuildID(rawValue: 10))
        #expect(channel.name == "general" && channel.topic == "chat")
        #expect(channel.flags?.contains(.isSpoilerChannel) == true)
        #expect(channel.flags?.rawValue == (1 << 63) | (1 << 21))

        guard case .guild(let guild) = channel.details else { Issue.record("Expected guild details"); return }
        #expect(guild.position == 0 && guild.isNSFW == false)
        #expect(guild.parentID == ChannelID(rawValue: 11))
        #expect(guild.lastActivity == .message(.init(rawValue: 99)))
        #expect(guild.lastPinTimestamp == Date(timeIntervalSince1970: 1_798_550_055.123456))
        #expect(guild.rateLimitPerUser == 0 && guild.defaultThreadRateLimitPerUser == 12)
        #expect(guild.defaultAutoArchiveDuration == 1440)
        #expect(guild.permissions?.description == "18446744073709551617")
        #expect(guild.appPermissions?.description == "3")
        #expect(guild.voice == nil && guild.forum == nil)
        let overwrites = try #require(guild.permissionOverwrites)
        #expect(overwrites.map(\.target) == [
            .role(.init(rawValue: UInt64.max)), .member(.init(rawValue: 13)), .unknown(type: 71, id: 14),
        ])
        #expect(overwrites.first?.allow.description == "00018446744073709551617")
        #expect(overwrites.dropFirst().first?.deny.description == "340282366920938463463374607431768211456")
    }

    @Test func distinguishesCategoriesVoiceChannelsAndUnknownKinds() throws {
        let category = try decode(#"{"id":"1","type":4,"name":"Games","parent_id":null,"permission_overwrites":[]}"#)
        guard case .guild(let categoryDetails) = category.details else { Issue.record("Expected category"); return }
        #expect(category.kind == .guildCategory)
        #expect(category.guildID == nil && category.flags == nil)
        #expect(categoryDetails.permissionOverwrites?.isEmpty == true)
        #expect(categoryDetails.parentID == nil && categoryDetails.position == nil)
        #expect(categoryDetails.voice == nil && categoryDetails.forum == nil)

        for kind: DiscordChannelType in [.guildVoice, .guildStageVoice] {
            let channel = try decode("""
                {"id":"2","type":\(kind.rawValue),"bitrate":64000,"user_limit":0,"rtc_region":null,"video_quality_mode":92}
                """)
            guard case .guild(let details) = channel.details else { Issue.record("Expected voice details"); return }
            #expect(details.voice?.bitrate == 64_000)
            #expect(details.voice?.userLimit == 0 && details.voice?.rtcRegion == nil)
            #expect(details.voice?.videoQualityMode == 92)
            #expect(details.permissionOverwrites == nil)
        }

        let unknown = try decode(#"{"id":"3","type":117,"flags":18446744073709551615,"topic":null}"#)
        #expect(unknown.kind.rawValue == 117)
        #expect(unknown.flags?.rawValue == UInt64.max && unknown.topic == nil)
        guard case .unknown = unknown.details else { Issue.record("Expected unknown details"); return }

        let unknownGuild = try decode(#"{"id":"4","type":117,"guild_id":"10","position":2}"#)
        guard case .guild(let details) = unknownGuild.details else { Issue.record("Expected guild details"); return }
        #expect(unknownGuild.kind.rawValue == 117 && details.position == 2)
    }

    @Test func forumAndMediaPreserveTagsAndLastThread() throws {
        let forum = try decode("""
            {"id":"1","type":15,"last_message_id":"12","flags":16,"default_sort_order":81,"default_forum_layout":82,
            "available_tags":[{"id":"500","name":"Custom","moderated":true,"emoji_id":"600","emoji_name":null},
              {"id":"501","name":"Unicode","moderated":false,"emoji_id":null,"emoji_name":"🌱"}],
            "default_reaction_emoji":{"emoji_id":"600","emoji_name":null}}
            """)
        guard case .guild(let guild) = forum.details else { Issue.record("Expected forum details"); return }
        #expect(guild.lastActivity == .thread(.init(rawValue: 12)))
        #expect(forum.flags == [.requireTag])
        #expect(guild.forum?.defaultSortOrder == 81 && guild.forum?.defaultForumLayout == 82)
        #expect(guild.forum?.defaultReactionEmoji?.emojiID == EmojiID(rawValue: 600))
        let tags = try #require(guild.forum?.availableTags)
        #expect(tags.map(\.id) == [ForumTagID(rawValue: 500), ForumTagID(rawValue: 501)])
        #expect(tags.first?.name == "Custom" && tags.first?.moderated == true && tags.first?.emojiName == nil)
        #expect(tags.last?.emojiID == nil && tags.last?.emojiName == "🌱" && tags.last?.moderated == false)

        let media = try decode("""
            {"id":"2","type":16,"last_message_id":null,"available_tags":[],"default_sort_order":null,
            "default_reaction_emoji":null,"flags":32768}
            """)
        guard case .guild(let mediaDetails) = media.details else { Issue.record("Expected media details"); return }
        #expect(media.kind == .guildMedia && media.flags == [.hideMediaDownloadOptions])
        #expect(mediaDetails.lastActivity == nil && mediaDetails.forum?.availableTags?.isEmpty == true)
        #expect(mediaDetails.forum?.defaultReactionEmoji == nil && mediaDetails.forum?.defaultSortOrder == nil)
        #expect(mediaDetails.forum?.defaultForumLayout == nil)
    }

    @Test func threadPayloadSupportsMembershipAndPartialMetadata() throws {
        let channel = try decode("""
            {"id":"1","type":12,"guild_id":"10","parent_id":"2","owner_id":"3","last_message_id":"4",
            "flags":2,"rate_limit_per_user":10,"message_count":0,"member_count":1,"total_message_sent":2,
            "applied_tags":["500"],"thread_metadata":{"archived":false,"auto_archive_duration":1440,
            "archive_timestamp":null,"locked":true,"invitable":false,"create_timestamp":"2026-12-29T13:14:15Z"},
            "member":{"join_timestamp":"2026-12-29T13:14:15Z","flags":9223372036854775808}}
            """)
        guard case .thread(let thread) = channel.details else { Issue.record("Expected thread details"); return }
        #expect(channel.kind == .privateThread && channel.flags == [.pinned])
        #expect(thread.parentID == ChannelID(rawValue: 2) && thread.ownerID == UserID(rawValue: 3))
        #expect(thread.lastMessageID == MessageID(rawValue: 4) && thread.lastPinTimestamp == nil)
        #expect(thread.rateLimitPerUser == 10 && thread.totalMessagesSent == 2)
        #expect(thread.messageCount == 0 && thread.memberCount == 1)
        #expect(thread.appliedTags == [ForumTagID(rawValue: 500)])
        #expect(thread.metadata?.archived == false && thread.metadata?.locked == true && thread.metadata?.invitable == false)
        #expect(thread.metadata?.autoArchiveDuration == 1440 && thread.metadata?.archiveTimestamp == nil)
        #expect(thread.metadata?.creationTimestamp == Date(timeIntervalSince1970: 1_798_550_055))
        #expect(thread.member?.threadID == nil && thread.member?.userID == nil)
        #expect(thread.member?.joinTimestamp == thread.metadata?.creationTimestamp)
        #expect(thread.member?.flags == 1 << 63)

        for kind: DiscordChannelType in [.announcementThread, .publicThread] {
            let partial = try decode(#"{"id":"1","type":\#(kind.rawValue),"thread_metadata":{"archived":true}}"#)
            guard case .thread(let details) = partial.details else { Issue.record("Expected partial thread"); return }
            #expect(details.metadata?.archived == true)
            #expect(details.metadata?.locked == nil && details.messageCount == nil && details.member == nil)
        }
    }

    @Test func directMessagesDoNotRequireGuildFieldsOrCompleteRecipients() throws {
        let direct = try decode("""
            {"id":"1","type":1,"last_message_id":"4",
            "recipients":[{"id":"2","username":"fixture","discriminator":"0","global_name":"Fixture"}]}
            """)
        guard case .directMessage(let dm) = direct.details else { Issue.record("Expected DM"); return }
        #expect(direct.guildID == nil && dm.lastMessageID == MessageID(rawValue: 4))
        #expect(dm.recipients?.first?.globalName == "Fixture" && dm.recipients?.first?.avatar == nil)
        #expect(dm.ownerID == nil && dm.isManaged == nil)

        let group = try decode(#"{"id":"2","type":3,"name":null,"icon":null,"owner_id":"3","application_id":"8","managed":false}"#)
        guard case .directMessage(let dm) = group.details else { Issue.record("Expected group DM"); return }
        #expect(group.kind == .groupDirectMessage && group.name == nil && dm.icon == nil)
        #expect(dm.recipients == nil && dm.isManaged == false)
        #expect(dm.ownerID == UserID(rawValue: 3) && dm.applicationID == ApplicationID(rawValue: 8))
    }

    private func decode(_ json: String) throws -> DiscordChannel {
        try JSONDecoder().decode(DiscordChannel.self, from: Data(json.utf8))
    }
}
