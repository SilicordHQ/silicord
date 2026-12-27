# Silicord engineering contract

## Scope and priorities

- Support only Apple Silicon (arm64) and macOS 26.6+. Use the latest stable, officially documented Discord bot APIs. Treat official Discord and Apple documentation as authoritative.
- Work toward comprehensive bot API coverage, including voice and audio. Do not add self-bots, undocumented endpoints, legacy platform support, or speculative functionality.
- Prioritize correctness and protocol compliance; security and concurrency safety; reliability and resource lifecycle; performance and resource efficiency; maintainability; API ergonomics; feature completeness, in that order. Do not optimize for development speed. Save tokens without compromising quality.

## Engineering

- Use modern Swift with strict concurrency. Prefer async/await, AsyncSequence, Sendable, structured concurrency, and appropriate isolation. Make cancellation, concurrency bounds, backpressure, and deterministic cleanup explicit where relevant.
- Avoid unnecessary unsafe code, unchecked Sendable, force unwraps, and suppressed diagnostics. Default to Apple frameworks and system libraries; justify any third-party dependency and obtain explicit owner approval first.
- Balance throughput, latency, memory, idle CPU, and energy. Measure before making performance claims.
- Provide ergonomic high-level APIs and accessible low-level components. Keep files and modules cohesive; introduce abstractions only when needed.

## Verification and security

- Verify on local Apple Silicon. Do not add GitHub Actions or hosted CI unless explicitly requested. Use deterministic offline tests by default and Swift Testing unless a concrete requirement calls for XCTest. Cover regressions and relevant failures; use benchmarks, stress tests, and sanitizers as appropriate.
- Make live Discord tests opt-in and confine them to the dedicated test environment. Never stress-test live Discord services. Follow Discord authentication, permission, and rate-limit requirements.
- Keep dedicated test credentials in the ignored local `.env`. SwiftPM does not load it. Access secrets only when necessary for an explicitly scoped live operation. Never expose secrets in source, logs, summaries, command output, tests, docs, or GitHub. Never commit credentials or sensitive test artifacts.
- Verify affected tests and relevant builds before merging or publishing. Release only after debug and release builds and tests pass, with no project-generated warnings or known critical defects, accurate docs, and applicable integrations verified. Report only checks performed; distinguish declared from tested compatibility.

## Git and releases

- Run routine git and gh operations autonomously. Choose direct commits or temporary branches based on risk and complexity. Use Conventional Commits; open PRs when useful, merge verified work, and delete merged development branches. Manage concrete GitHub issues without duplication.
- Obtain explicit approval before force pushes, destructive history rewrites, deleting repositories or unmerged work, or changing credentials or access. Publish releases only within assigned release scope. Read-only audits may file authorized, evidence-backed issues but must not modify implementation.
- Use SemVer starting at v0.1.0. Preserve public API compatibility in patches. Justify pre-1.0 minor breaking changes and provide migration guidance. Avoid unnecessary shims. Reserve v1.0.0 for genuine API and architectural maturity.

## Documentation

- Write concise, natural technical English. Do not use em dashes, AI-style filler, marketing, exaggerated claims, redundant headings, or repetitive conclusions.
- Make code self-explanatory through naming, structure, and types. Do not use comments that restate implementation, decorative separators, or commented-out code. Retain concise comments only for non-obvious protocol requirements, concurrency invariants, security constraints, safety requirements, and justified workarounds. Retain meaningful public API DocC documentation.
- Apply this commenting policy to new and modified code without unrelated repository-wide cleanup. Keep the README, changelog, examples, and contribution guidance accurate as they develop.
- When needed, build the documentation site in a separate `silicord-website` repository with Astro Starlight and deploy it manually through Netlify. Do not start it prematurely.

## Codex workflow

- Stay within the assigned mission. Work single-agent unless explicitly authorized to delegate. Reuse context and repository knowledge; inspect only relevant files unless broader investigation is justified.
- Batch related changes and checks. Avoid redundant planning, discovery, narration, and tool calls. Do not trade correctness or verification for fewer tokens. Report concise, evidence-based outcomes, limitations, and blockers. Do not start unrelated missions.
