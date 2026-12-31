# Repository Agent Instructions

## UI design

- Read [DESIGN.md](DESIGN.md) before changing UI layout, styling, or shared components.
- Follow its role-based shape, spacing, typography, sizing, and alignment rules. Reuse
  shared components such as `PasketShape`, `PasketButtonStyle`, and `SettingsToggleRow`
  for equivalent controls instead of duplicating local style definitions.
- When changing a shared design rule, review its affected uses and update `DESIGN.md`
  alongside the implementation. Document the role and rationale for new exceptions;
  do not introduce unexplained one-off values for equivalent controls.
- Preserve accessibility labels and identifiers, keyboard behavior, and interaction states.
  Follow the validation guidance in `DESIGN.md` and the build requirements below.
- Report compilation and visual or interaction validation separately. If UI inspection
  is unavailable, identify the remaining checks without claiming visual verification.
- For documentation-only changes, check consistency with the implementation and verify
  document links; an app build is not required.

## README and screenshots

- The [README feature tour](README.md#features) also supplies the personal site.
  Update the affected descriptions and screenshots together when a change makes
  either outdated. Keep image paths stable and use fictional data.
- Show the app's actual views in the default Liquid Glass appearance over a
  consistent sample wallpaper. Check that the glass picks up the background
  colors and that active controls, selections, menus and previews match the
  running app. Regenerate any screenshot that falls back to a flat gray panel.
- Follow the [screenshot instructions](docs/DEVELOPMENT.md#readme-screenshots)
  to refresh and inspect the affected images. Keep detailed steps in the
  [user guide](docs/USAGE.md).

## Submitting changes

- A request to submit changes to this repository includes opening and merging
  a pull request unless the user specifies a narrower scope. Push the approved,
  GPG-signed commit to a topic branch. Never push directly to `main` from a
  local checkout.
- Open a draft PR against `main`, then mark it **Ready for review** to trigger
  [CI](docs/DEVELOPMENT.md#validation). If the head changes, return the PR to
  draft and mark it ready again to test the new commit.
- Wait for required checks and reviews, merge the PR, and verify the result
  on `main`. Report the PR link and merge commit. If blocked, report the
  outstanding check, review or conflict without bypassing branch protections.
- The individual approval, signing and automated version-bump rules below apply.

## Commit messages

- Every commit message must follow Conventional Commits: `<type>[optional scope][!]: <description>`.
- Use a lowercase type: `feat`, `fix`, `docs`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, or `revert`. Choose the type that describes the change; use `feat` for new functionality and `fix` for bug fixes.
- Write the subject and any body or footers in English. Keep the description concise, use the imperative mood, and omit a trailing period from the subject.
- Add a scope when it helps identify the affected area, such as `fix(clipboard): preserve selection after deleting a history item`.
- Mark breaking changes with `!` before the colon or a `BREAKING CHANGE:` footer.
- These message requirements do not waive individual commit approval or GPG signing requirements.
- Exception: the user permits unsigned version-bump commits created by
  `.github/workflows/bump-version.yml`. Manually choosing the release channel
  and bump type and dispatching that workflow authorizes its one predictable version-bump commit
  and corresponding tag, without a second approval. The workflow must display
  the exact change and commit message and pass validation before committing.
  All other commits still require individual approval and GPG signing.

## Build validation

- Validate app changes with an unsigned build. The user authorizes disabling app code signing for this validation command:

  ```sh
  xcodebuild -project pasket.xcodeproj -scheme pasket -configuration Debug -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO build
  ```

- Use this unsigned build from the start; do not first attempt a signed build or test certificate availability.
- Do not create, install, repair, or change signing certificates, provisioning profiles, keychains, or developer account settings unless the user explicitly requests that work.
- Keep the signing override scoped to the build command. Do not change the project's signing settings.
- If Swift macro compilation fails with `sandbox-exec: sandbox_apply: Operation not permitted`, request approval to rerun the same unsigned build outside the sandbox. Do not change the toolchain or signing settings to work around that sandbox restriction.
- Confirm the full app compiles successfully before reporting compilation as passed. Core tests alone do not validate the SwiftUI app, and compilation alone does not establish that UI behavior was manually verified.
- These instructions concern app code signing only. All requirements for GPG-signed Git commits and individual commit approval remain in effect.
