# KiraTweakHub

A standalone Objective-C iOS tweak dylib that presents a small in-app control panel and discovers app-bundled dylibs.

## What it does

- Opens from a 3-finger single tap.
- Scans app-owned directories for `.dylib` files.
- Hides `KiraTweakHub.dylib` itself and common runtime libraries.
- Shows only discovered files.
- Keeps every tweak OFF until the user enables it.
- Allows multiple selections at once.
- Saves selected names and loads them at the next process launch.
- Uses `dlopen()` for runtime loading.
- `Apply & Restart` saves selections and offers to close the process. iOS does not provide a supported API for self-relaunch; reopen the app normally after it closes.

## Build with GitHub Actions

1. Create a new GitHub repository.
2. Put this project at the repository root.
3. Push to `main`.
4. Open **Actions → Build KiraTweakHub → Run workflow**.
5. Download the `KiraTweakHub-build` artifact.

The workflow is configured for a macOS runner and uses Theos to build the dylib. Theos is a cross-platform build system for iOS/macOS projects.

## Important runtime note

A dylib has to be compatible with the target process and its signing/runtime environment. Loading a dylib cannot safely undo hooks that have already executed; that is why this project treats saved selection as a startup-load decision.

The current scanner intentionally searches the app bundle and selected subdirectories. If your injected dylibs live in one specific folder, narrow `scanRoots` in `KiraTweakHub.m` to that folder to avoid showing dependency/framework dylibs.
