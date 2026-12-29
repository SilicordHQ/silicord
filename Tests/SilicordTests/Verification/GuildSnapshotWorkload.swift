import Foundation
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(3)), .enabled(if: ProcessInfo.processInfo.environment["SILICORD_WORKLOAD"] == "guild-rest-snapshot"))
struct GuildSnapshotWorkload {
    @Test func run() throws {
        let body = Data("{\(GuildResourceWorkloads.restGuildFields)}".utf8)
        for run in 0...5 {
            try ReleaseWorkloads().measureBatches("rest-guild-snapshot-\(body.count)B", batches: run == 0 ? 2 : 40,
                                                   size: 16, report: run > 0) {
                var checksum: UInt64 = 0
                for _ in 0..<16 {
                    let guild = try DiscordRESTClient.decode(DiscordGuild.self, from: body)
                    guard guild.roles.count == 80, guild.approximateMemberCount == 24000,
                          guild.roles.last?.permissions.description == "18446744073709551617" else {
                        throw FixtureError.missingRequest
                    }
                    checksum &+= UInt64(guild.roles.count)
                }
                return checksum
            }
        }
    }
}
