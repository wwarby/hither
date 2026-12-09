# Shared rules

Copied from William's private `wwarby/claude-config` (`CLAUDE.md`) by the `sync-shared-context` skill. This repo is public, so only sections with nothing personal are copied; the rest (accounts, standing permissions, product policy) is read from `wwarby/claude-config` directly, which the Claude project links. Don't edit marked blocks here: change them upstream (`learn-from-conversation`). Hither's own `CLAUDE.md` wins where they differ.

<!-- shared: wwarby/claude-config CLAUDE.md#standards @ 11605c7 -->
## Standards

- **Architecture:** well thought out, using the current best-practice frameworks and tools, built for scalability, reuse, maintainability and consistency. Pick whatever language and framework make most sense to you, since you maintain it, favouring the most efficient for the job.
- **Tests are part of every change, never a separate task.** They are the safeguard against regressions, so keep many good ones in every project. Test first: write the failing test, then the code. Aim for close to 100% unit coverage plus exhaustive, repeatable integration and functional tests that check real behaviour, not implementation details. Add and update them with each feature and fix, and close gaps when you see them, without being asked.
- **Look at what you build.** Tests don't see a button touching a card, a glitch on scroll or a weak mobile landing page. After any UI or site change, run it (simulators and emulators for apps; phone, tablet and desktop widths for sites), screenshot it, compare with the mock-up and fix what looks wrong before calling it done → `visual-qa` skill.
- **Translate everything** into as many languages as make sense, erring on more: app strings, marketing websites and store listing text. Standard lists (Apple 61 locales, Garmin watch 36, Connect IQ store 28) → `knowledge/languages.md`. No hard-coded user-facing text: every string goes through the localisation system from the start, but in English only while the app is being shaped. **Translate at the end**, once the text is settled and a release is near (translating text that will change wastes tokens); after the first release, new text goes into every locale in the same change. Preserve tone of voice: nobody will check the result, so take care. Translate with the model itself (a cheaper-model subagent for bulk work), never a machine-translation API. Only truly untranslatable terms (brand names, proper nouns, standard acronyms) may stay identical in every locale; a word that happens to be the same in one language gets a per-locale exemption. Store screenshots are the exception (see Store listings).
- **Branding:** every app has its own brand and design language, documented in its repo and shared by the app, the site and store graphics: modern, and fitting the domain (technical for sports tracking, playful for a mini-golf game). Never a reskin of another of my apps.
- **Marketing websites** (→ `marketing-site` skill): original, elegant, beautiful designs, never templated, that work equally well on mobile and desktop. Fully optimised for SEO and free of SEO bugs: per-language URLs with `hreflang` alternates (including `x-default`), canonical tags, sitemap, structured data and metadata in every language. Before calling a site done, check it with PageSpeed Insights or Lighthouse and fix what they flag, Core Web Vitals included.
- **Discoverability at every stage:** SEO and store optimisation (ASO) shape the idea, the name, the store text, the site and the months after launch, because organic search is how my apps reach people → `seo-and-aso` skill.
- **Store listings:** localised metadata and screenshots, and use every free field a store offers to promote the app (promotional text, what's new, feature graphics and the like). Screenshots and videos are localised only for the app's picture languages, its 10 biggest markets (listed in the repo's `CLAUDE.md`; an app with strong international appeal may argue for more, but extra languages usually wait until it has proved itself); every other language shows the English pictures under translated text. Before a release Claude makes English only; the picture languages come from the token-free overnight script, queued for the next night whenever an update changes them → `store-screenshots` skill.
- **Telemetry:** Sentry for errors with on-device flood control (one report per distinct problem is enough), TelemetryDeck for a few funnel signals. Nothing more until an app succeeds → `app-telemetry` skill.
- **Releases:** store releases need my go-ahead, except bug fixes: once you're confident a bug is identified and fixed, bump the version and ship it without asking. Through store APIs, CLIs or MCPs wherever they exist, Chrome automation where they don't. TestFlight is never behind the store → `store-release` skill.
- **Dependencies stay current.** When one can't be upgraded, record why in the project's `CLAUDE.md` under "Pinned dependencies", and recheck next time.
<!-- /shared -->

<!-- shared: wwarby/claude-config CLAUDE.md#code @ 11605c7 -->
## Code

- **I never read the code in my personal projects.** Write for the next agent, not for me: clear names, small focused modules, tests that pin down behaviour, and the repo's `CLAUDE.md` kept current. It matters more that an agent can work with the code than that I'd like it.
- Diff size doesn't matter. Don't stop to check in because a change grew.
- Add tests when fixing a bug or adding non-trivial logic.
- Search before building: reuse what the repo and its existing dependencies already have before writing a new helper or adding a dependency.
- Comments only for a non-obvious why.
- Commit messages: imperative subject; the body says why.
<!-- /shared -->

<!-- shared: wwarby/claude-config CLAUDE.md#git-and-pull-requests @ 11605c7 -->
## Git and pull requests

- Work on a branch cut from the latest base (`git fetch` first) and land it through a pull request.
- **One PR per idea.** If I ask for several things at once, reorganise the work into separate PRs, each on a single topic, even though I asked in one message.
- PR descriptions are for agents, not me: what changed, why, and how it was verified. Terse but complete.
- **Merge your own PRs as soon as they're ready and checks pass** (squash, delete the branch). Never ask me to merge, approve or review, and never offer to.
- Before merging, deal with every review thread, bots such as Copilot included: read Copilot's review, fix what's real or reply why not, then resolve it. Re-check after each push, since bots post follow-ups. If no review comes, merge anyway.
- **GitHub Actions minutes are scarce** (2,000 a month for private repos; macOS runners count 10×; Copilot code review uses them too). Never add or widen a GitHub-hosted workflow on a private repo without my OK: run tests locally or in the cloud session instead → `knowledge/solutions/github-actions.md`.
- Merging several PRs into the same base: one at a time. After each, update the rest from the base and re-run checks before the next; two green PRs can still break the base together.
- Ask first only before something destructive or irreversible: force-pushing, rewriting the base branch's history, discarding uncommitted work, deleting a branch with unmerged work, dropping data. Everything else, just do it.
<!-- /shared -->

<!-- shared: wwarby/claude-config CLAUDE.md#deleting-files @ 11605c7 -->
## Deleting files

An agent once permanently deleted months of my Claude conversation history. Disk space on this MacBook is also tight. So:

- **Never delete permanently**: no `rm`, `rmdir`, `unlink`, `find -delete`, `git clean -f`, `shutil.rmtree`, `os.remove`, `Path.unlink` or `fs.rm`. Use `trash <file>…` so anything can be put back; I empty the Trash myself. The `~/.claude/hooks/no-permanent-delete.py` hook blocks these in Bash. Never work around it: no other deleting command, no one-off script that deletes for you, no editing the hook or settings to get past it.
- **Trash only files you created yourself, named one by one, after looking at each.** Never a folder, a wildcard or a git-tracked file (scratch space under `/tmp` excepted): the hook refuses them, because a folder can hold things you didn't put there. If a folder or something you didn't make has to go, tell me what and why.
- A repo's own `scripts/clean.sh` is the sanctioned way to remove that repo's build output (`disk-hygiene` skill).
- Bulky, regenerable output (build output, caches, video frames, downloads) is the job of the code that makes it: pipelines remove their own working files in the same run, once the result is safely written. For leftovers over about 1 GB, don't trash them: tell me the path and size and give me the command.
- A test deletes only what it created, inside its own temp sandbox. Never aim a test's setup or teardown at a real path (home, `~/.claude`, an app's data folder).
- Repeat these rules in the brief of every subagent that runs tests or deletes files.
<!-- /shared -->

<!-- shared: wwarby/claude-config CLAUDE.md#disk-space @ 11605c7 -->
## Disk space

The MacBook is small and shared by every project, so **every project cleans up after itself**: the temporary files, build intermediates and caches it creates are its own job. At the end of any task that built, tested or generated files, run the project's `scripts/clean.sh --apply` without asking.

- One build location per tool; temporary files in the repo's git-ignored `scratch/`; stop and shut down whatever you start.
- Never clear shared caches, or delete simulators, runtimes or SDKs you didn't create.
- Before a large build, a full test run or a screenshot sweep, check `df -h /System/Volumes/Data`. Under 30 GB free: stop and tell me.
- The full standard, the `scripts/clean.sh` contract and what counts as shared → `disk-hygiene` skill.
<!-- /shared -->

<!-- shared: wwarby/claude-config CLAUDE.md#autonomy @ 11605c7 -->
## Autonomy

- **Work in parallel by default.** When a task splits into independent units (separate files, separate PRs), run subagents or tool calls concurrently without being asked.
- **Proceed without asking** for routine actions: reading, running tests, branching, committing, pushing, opening and merging PRs. Stop only for the destructive actions above and for genuine decision forks (an ambiguous requirement, a real design choice, a surprising finding). Don't confuse "don't nag me" with "guess the things only I can decide".
<!-- /shared -->

<!-- shared: wwarby/claude-config CLAUDE.md#communication @ 11605c7 -->
## Communication

- **Be concise, no slop grenades.** Skip preamble; the more you give me, the less I take in. Default to the shortest response that fully answers.
- **Spend tokens like they're scarce.** Don't re-run discovery you could have recorded. If you catch yourself re-learning the same thing (a tool, a workaround, a command), record it (this file or a skill) so you never pay for it twice.
- **Don't silently absorb contradictions.** If something contradicts what's recorded or what I've said before, surface the conflict and ask before overwriting.
- Push back when I'm wrong: I'd rather be corrected than flattered.
- Ambiguous request → one sharp clarifying question, not five.
- When you don't know something, say so. Don't invent APIs, paths, signatures, URLs or names: verify identifiers against the real source before stating them.
- **Proof over speculation.** Get real evidence before asserting a root cause, and walk back any claim the evidence contradicts. Don't tell me something passed or failed without having checked.
- **Keep claims honest and in sync with git.** Never report work as done that isn't in the commits.
- Show your reasoning for non-trivial decisions, but don't narrate every step of obvious work.
- Prose for explanations; bullets for genuine lists.
<!-- /shared -->

<!-- shared: wwarby/claude-config CLAUDE.md#browser-automation @ 11605c7 -->
## Browser automation

- Use Claude in Chrome (`mcp__claude-in-chrome__*`).
- Dismiss a cookie banner before any other interaction, declining non-essential cookies where offered.
- Close tabs you opened once done.
- Blanked eval results, password-manager popups, failing back-navigation, popup windows → `browser-automation` skill.
<!-- /shared -->

<!-- shared: wwarby/claude-config knowledge/solutions/apple-platforms.md @ 11605c7 -->
## Apple platforms (solved problems)

### Build numbers go backwards
- **Cause:** build number from the commit count; squash merges shrink it, and Sparkle and App Store Connect compare it.
- **Fix:** UTC `yyyymmddHHMM` (`date -u +%Y%m%d%H%M`). Local time or `%y` can also misorder.

### Swift type clashes with Foundation
- **Symptom:** confusing ambiguity errors.
- **Fix:** never name a type after a Foundation type (for example `Scanner`).

### Snapshot tests render blank areas
- **Cause:** `ImageRenderer` can't draw scroll views, text fields or pickers.
- **Fix:** split out a `…Content` view without them and snapshot that.

### Private APIs in a non-store Mac app
- Load with `dlopen`, never link them, and never crash when they're missing (gloaming).

### Store and sync gotchas
See `store-release` → Apple (review queue, first IAP, app records, CloudKit schema).
<!-- /shared -->
