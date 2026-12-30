# Silicord engineering contract

## Scope and design

- Support only Apple Silicon (arm64) and macOS 26.6+. Use the latest stable, officially documented Discord bot APIs. Treat official Discord and Apple documentation as authoritative.
- Work toward comprehensive bot API coverage, including voice and audio. Do not add self-bots, undocumented endpoints, legacy platform support, or speculative functionality.
- Prioritize correctness and protocol compliance, then security and concurrency safety, reliability and resource lifecycle, performance and resource efficiency, maintainability, API ergonomics, and feature completeness.
- Use modern Swift with strict concurrency. Prefer async/await, AsyncSequence, Sendable, structured concurrency, and appropriate isolation. Make cancellation, concurrency bounds, backpressure, and deterministic cleanup explicit where relevant.
- Avoid unnecessary unsafe code, unchecked Sendable, force unwraps, and suppressed diagnostics. Prefer Apple frameworks and system libraries. Justify third-party dependencies and obtain owner approval first.
- Balance throughput, latency, memory, idle CPU, and energy. Provide ergonomic high-level APIs and accessible low-level components. Keep modules cohesive and add abstractions only when needed.

## Verification and releases

- Verify on local Apple Silicon. Use deterministic offline tests by default and Swift Testing unless XCTest is required. Use benchmarks, stress tests, and sanitizers as appropriate. Do not add hosted CI unless explicitly requested.
- Keep live Discord tests opt-in and confined to the dedicated test environment. Never stress-test live Discord. Follow Discord authentication, permission, and rate-limit requirements.
- Keep test credentials in the ignored local `.env`, which SwiftPM does not load. Access them only for explicitly scoped live operations. Never expose or commit credentials or sensitive test artifacts.
- Verify affected builds and tests before merging or publishing. Release only within assigned scope after debug and release builds and tests pass, with accurate docs, applicable integration checks, no project-generated warnings, and no known critical defects. Distinguish declared from tested compatibility.
- Use Conventional Commits. Choose direct commits or short-lived branches by risk. Use PRs when useful, delete merged development branches, and avoid duplicate issues. Read-only audits may file authorized, evidence-backed issues but must not change implementation.
- Work single-agent unless delegation is explicitly authorized.
- Obtain explicit approval for force pushes, destructive history rewrites, deletion of repositories or unmerged work, and credential or access changes.
- Use SemVer starting at v0.1.0. Preserve public API compatibility in patches. Justify pre-1.0 minor breaking changes and document migration. Avoid unnecessary shims. Reserve v1.0.0 for API and architectural maturity.

## Documentation and source style

- Write concise, natural technical prose without em dashes, filler, or exaggerated claims. Keep the README, changelog, examples, and contribution guidance accurate.
- In every maintained source language, keep implementation comments minimal and limited to non-obvious technical information, such as protocol constraints, concurrency invariants, or justified workarounds. No decorative separators, redundant commentary, or commented-out code. Keep public API documentation concise and useful; preserve meaningful DocC.
- Apply the style to new or changed code without unrelated cleanup. Keep the Astro Starlight site in the separate `SilicordHQ/website` repository. Netlify builds the site from `main` on Git pushes.

## Storage maintenance

- Remove temporary mission scripts, diagnostics, and experiments at mission close. Inspect storage at meaningful milestones with `du -k -d 1 . .build` when `.build` exists.
- After successful framework releases, remove disposable build and verification output once required evidence is retained. Preserve incremental caches during active development unless storage pressure warrants removal.
- Review exact targets before deletion. Confirm each is regenerable, untracked (`git ls-files -- <path>` returns nothing), physically inside the repository, and idle (check build processes and open files). Reject unexpected symlinks and paths outside the repository; do not follow symlinks during deletion. Use explicit paths and required approvals, never blanket Git cleanup.
- Preserve tracked files, Git metadata, credentials and environment files, lockfiles, uncommitted work, required verification evidence, non-regenerable files, and global caches and toolchains.
