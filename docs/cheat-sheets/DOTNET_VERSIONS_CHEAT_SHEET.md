# .NET Versions Cheat Sheet

A compact guide to the versions in a .NET build: what the channel, release, runtime, and SDK versions mean, where each one is
published, which SDK and runtime a command picks, and what `global.json`, `Directory.Build.props`, a `*.csproj`, the TFM, and
the RID each control. The example numbers are taken from the release metadata and a workstation, as of 2026-12-01.

Official references: [.NET versioning](https://learn.microsoft.com/dotnet/core/versions/) and
[Select the .NET version to use](https://learn.microsoft.com/dotnet/core/versions/selection) on Microsoft Learn.

- [.NET Versions Cheat Sheet](#net-versions-cheat-sheet)
  - [1. The Pieces](#1-the-pieces)
  - [2. Version Numbers](#2-version-numbers)
  - [3. The Authoritative Sources](#3-the-authoritative-sources)
  - [4. Querying the Release Metadata](#4-querying-the-release-metadata)
  - [5. What the `dotnet` Commands Show](#5-what-the-dotnet-commands-show)
  - [6. SDK Selection and `global.json`](#6-sdk-selection-and-globaljson)
  - [7. Runtime Selection (Running an App)](#7-runtime-selection-running-an-app)
  - [8. What the SDK Version Decides](#8-what-the-sdk-version-decides)
  - [9. `Directory.Build.props` and the `*.csproj`](#9-directorybuildprops-and-the-csproj)
  - [10. Target Framework Moniker (TFM)](#10-target-framework-moniker-tfm)
  - [11. Runtime Identifier (RID)](#11-runtime-identifier-rid)
  - [12. Things That Bite](#12-things-that-bite)
  - [References](#references)

## 1. The Pieces

| Piece                    | What it is                                                                     | Where it lives                                     |
|:-------------------------|:-------------------------------------------------------------------------------|:---------------------------------------------------|
| `dotnet` (the muxer)     | the one executable you call; dispatches to an SDK command or runs an app       | `$DOTNET_ROOT/dotnet`                              |
| host (`hostfxr`)         | the library the muxer loads; picks the SDK and the runtime; highest one wins   | `$DOTNET_ROOT/host/fxr/<version>/`                 |
| runtime (shared fwk)     | runs apps: `Microsoft.NETCore.App`, plus `Microsoft.AspNetCore.App`, etc.      | `$DOTNET_ROOT/shared/<framework>/<version>/`       |
| SDK                      | builds apps: CLI commands, MSBuild, Roslyn, NuGet, the targeting packs         | `$DOTNET_ROOT/sdk/<version>/`                      |
| targeting (ref) packs    | the reference assemblies a TFM compiles against                                | `$DOTNET_ROOT/packs/Microsoft.NETCore.App.Ref/...` |
| `global.json`            | selects the SDK for every command run in its directory tree                    | the repo root                                      |
| `Directory.Build.props`  | MSBuild properties shared by every project below it                            | the repo root (or any parent of a project)         |
| `*.csproj`               | one project: TFM, output type, RID, package metadata                           | the project directory                              |

The SDK **builds** and the runtime **runs**. Every SDK ships with one runtime of its channel (the `runtime-version` of the SDK
in the release metadata), so installing SDK `10.0.402` also installs runtime `10.0.13`.

## 2. Version Numbers

| Level         | Example     | Format              | Meaning                                                                          |
|:--------------|:------------|:--------------------|:---------------------------------------------------------------------------------|
| channel       | `10.0`      | `major.minor`       | a product line; one per year, every November; the TFM follows it (`net10.0`)     |
| release       | `10.0.15`   | `major.minor.patch` | a monthly servicing bundle (runtime + SDKs), usually on Patch Tuesday            |
| runtime       | `10.0.15`   | `major.minor.patch` | the runtime in a release; nearly always equal to the release version             |
| SDK           | `10.0.404`  | `major.minor.Fpp`   | feature band `F` (`4xx`) and patch `pp` (`04`) within the band                   |
| release type  | `lts`/`sts` | —                   | long-term (3 years, even majors) or standard-term support (2 years since .NET 9) |
| support phase | `active`    | —                   | `preview`, `go-live`, `active`, `maintenance`, `eol`                             |

SDK feature bands:

- **A new band starts with a quarterly feature release** (`100` in November, then `200`, `300`, `400`), each with a newer
  MSBuild, Roslyn, and NuGet. Within a band, a patch (`401` → `402`) only fixes bugs and security issues.
- **A release can ship several SDKs, one per maintained band.** Release `10.0.15` shipped `10.0.404` and `10.0.115`; release
  `10.0.11` shipped `10.0.400`, `10.0.303`, and `10.0.111`. In the 10.0 data so far, a new band ends the previous one
  (`3xx` stopped at `10.0.303`), while `1xx` keeps getting patches (it is the band source-built distributions use).
- **Every SDK of a release carries the same runtime**: `10.0.404` and `10.0.115` both carry runtime `10.0.15`.
- **The C# version follows the channel**, not the band: every 10.0 SDK compiles C# 14 by default (`csharp-version` in the
  metadata).

## 3. The Authoritative Sources

| Source                                                                                      | Gives                                                   |
|:--------------------------------------------------------------------------------------------|:--------------------------------------------------------|
| <https://builds.dotnet.microsoft.com/dotnet/release-metadata/releases-index.json>           | one entry per channel: the latest release, runtime, SDK |
| `https://builds.dotnet.microsoft.com/dotnet/release-metadata/<channel>/releases.json`       | every release of one channel, with all SDKs and CVEs    |
| `https://builds.dotnet.microsoft.com/dotnet/release-metadata/<channel>/supported-os.json`   | the supported operating systems of one channel          |
| <https://github.com/dotnet/core/tree/main/release-notes>                                    | the same JSON files, plus the human-readable notes      |
| <https://aka.ms/dotnetcoresupport>                                                          | the support policy (the `lifecycle-policy` link)        |

The `releases-index.json` fields per channel:

| Field                 | Example (10.0)                | Meaning                                                                       |
|:----------------------|:------------------------------|:------------------------------------------------------------------------------|
| `channel-version`     | `10.0`                        | the channel                                                                   |
| `latest-release`      | `10.0.15`                     | the newest release (servicing bundle) of the channel                          |
| `latest-release-date` | `2026-11-10`                  | when it shipped                                                               |
| `latest-runtime`      | `10.0.15`                     | the runtime in that release                                                   |
| `latest-sdk`          | `10.0.404`                    | the **highest** SDK in that release: the newest band, not every band's latest |
| `security`            | `true`                        | the latest release fixes CVEs (the list is in `releases.json`)                |
| `release-type`        | `lts`                         | `lts` or `sts`                                                                |
| `support-phase`       | `active`                      | `preview`, `go-live`, `active`, `maintenance`, `eol`                          |
| `eol-date`            | `2028-11-14`                  | end of support                                                                |
| `releases.json`       | `.../10.0/releases.json`      | the channel's detail file                                                     |

In `<channel>/releases.json`, each element of `releases[]` has `release-version`, `release-date`, `security`, `cve-list`,
`runtime` (the runtime), `sdk` (the highest SDK), `sdks[]` (every SDK of the release, one per band), and
`aspnetcore-runtime`/`windowsdesktop`. Each SDK object has `version`, `runtime-version`, `csharp-version`, `vs-version`, and
the download `files[]`.

`dotnet sdk check` and `dotnet-install.sh --channel 10.0` read the same metadata. `dotnet sdk check` prints localized prose,
so scripts read the JSON instead.

## 4. Querying the Release Metadata

```bash
index=https://builds.dotnet.microsoft.com/dotnet/release-metadata/releases-index.json

# all channels: channel, type, phase, latest SDK, end of support
curl -sSL "$index" |
    jq -r '."releases-index"[] | [."channel-version", ."release-type", ."support-phase", ."latest-sdk", ."eol-date"] | @tsv'

# the latest SDK of one channel (the highest band)
curl -sSL "$index" | jq -r '."releases-index"[] | select(."channel-version" == "10.0") | ."latest-sdk"'

# the latest patch of one band (here 4xx); the regex skips previews like 10.0.100-rc.2.25502.107
curl -sSL https://builds.dotnet.microsoft.com/dotnet/release-metadata/10.0/releases.json |
    jq -r '[.releases[].sdks[].version | select(test("^10\\.0\\.4[0-9]{2}$"))] | max_by(split(".") | map(tonumber))'

# the runtime carried by one SDK
curl -sSL https://builds.dotnet.microsoft.com/dotnet/release-metadata/10.0/releases.json |
    jq -r '.releases[].sdks[] | select(.version == "10.0.402") | ."runtime-version"'
```

## 5. What the `dotnet` Commands Show

| Command                  | Shows                                                                         | Reads `global.json`?     |
|:-------------------------|:------------------------------------------------------------------------------|:-------------------------|
| `dotnet --version`       | the **one SDK selected for the current directory**                            | yes; fails (155) if none |
| `dotnet --list-sdks`     | **every** SDK installed under the muxer's `$DOTNET_ROOT`, with its path       | no; always works         |
| `dotnet --list-runtimes` | every installed shared framework and version                                  | no; always works         |
| `dotnet --info`          | the selected SDK, the host version, the machine's RID, and both lists above   | yes, but still succeeds  |
| `dotnet sdk check`       | each installed SDK and runtime against the release metadata (§3)              | no; needs the network    |

On a workstation with three SDKs (the same commands, two directories):

```text
$ dotnet --list-sdks                          # the same everywhere
10.0.203 [/home/valo/.dotnet/sdk]
10.0.402 [/home/valo/.dotnet/sdk]
10.0.404 [/home/valo/.dotnet/sdk]

$ dotnet --list-runtimes | grep NETCore       # the runtimes those three SDKs carry
Microsoft.NETCore.App 10.0.7 [/home/valo/.dotnet/shared/Microsoft.NETCore.App]
Microsoft.NETCore.App 10.0.13 [/home/valo/.dotnet/shared/Microsoft.NETCore.App]
Microsoft.NETCore.App 10.0.15 [/home/valo/.dotnet/shared/Microsoft.NETCore.App]

$ cd ~/repos/vm2/vm2.DevOps && dotnet --version    # global.json pins 10.0.402
10.0.402
$ cd /tmp && dotnet --version                       # no global.json: the highest installed
10.0.404
```

- **`--version` answers "which SDK builds here?"**, not "which SDKs are installed". It depends on the current directory,
  never on a project argument.
- **The `Host:` version in `dotnet --info` is the highest installed `hostfxr`**, which comes with the newest runtime
  (`10.0.15` here). It is not the SDK's runtime.
- **The `RID:` in `dotnet --info` is the machine's portable RID** (`linux-x64`), the default for `-r` when a command needs one.

## 6. SDK Selection and `global.json`

How the SDK is chosen for a command:

1. Search for `global.json` from the **current directory** upward; the first one found wins (no merging).
1. None found, or it has no `sdk.version`: use the **highest installed SDK**, previews included.
1. Otherwise apply `sdk.version`, `sdk.rollForward`, and `sdk.allowPrerelease` to the installed SDKs. Roll-forward never
   downloads anything.
1. Nothing matches: every SDK command fails with exit code **155**, "A compatible .NET SDK was not found", naming the
   requested version and the `global.json` file.

```json
{
    "sdk": {
        "version": "10.0.402",
        "rollForward": "disable",      // the vm2 pin: exact or fail
        "allowPrerelease": false
    },
    "msbuild-sdks": {
        "MSTest.Sdk": "4.0.0"          // versions of project SDKs (<Project Sdk="MSTest.Sdk">)
    },
    "test": {
        "runner": "Microsoft.Testing.Platform"   // .NET 10+: `dotnet test` runs MTP instead of VSTest
    }
}
```

The `rollForward` values, measured with SDKs `10.0.203`, `10.0.402`, `10.0.404` installed:

| `rollForward`             | Rule                                                                   | `10.0.402` → | `10.0.401` → | `10.0.200` → |
|:--------------------------|:-----------------------------------------------------------------------|:------------:|:------------:|:------------:|
| `disable`                 | the exact version, or fail                                             | `10.0.402`   | **155**      | **155**      |
| `patch` (the **default**) | the exact version; if missing, the latest patch of the same band       | `10.0.402`   | `10.0.404`   | `10.0.203`   |
| `latestPatch`             | the latest patch of the same band                                      | `10.0.404`   | `10.0.404`   | `10.0.203`   |
| `feature`                 | the latest patch of the band; if the band is missing, a higher band    | `10.0.404`   | `10.0.404`   | `10.0.203`   |
| `latestFeature`           | the highest band and patch of the same `major.minor`                   | `10.0.404`   | `10.0.404`   | `10.0.404`   |
| `minor`                   | like `feature`; if the `major.minor` is missing, a higher minor        | `10.0.404`   | `10.0.404`   | `10.0.203`   |
| `latestMinor`             | the highest minor, band, and patch of the same major                   | `10.0.404`   | `10.0.404`   | `10.0.404`   |
| `major`                   | like `minor`; if the major is missing, a higher major                  | `10.0.404`   | `10.0.404`   | `10.0.203`   |
| `latestMajor`             | the highest installed SDK; the default when there is no `sdk.version`  | `10.0.404`   | `10.0.404`   | `10.0.404`   |

- **The default is `patch`, not `latestPatch`**: an installed exact match wins. Every other policy except `disable` prefers
  the newest patch, even when the exact version is installed.
- **The non-`latest` policies stay in the requested band while it has any SDK** (`10.0.200` → `10.0.203`, never `10.0.404`);
  the `latest*` ones jump to the highest.
- **`allowPrerelease`** defaults to `true` outside Visual Studio when not set.
- **.NET 10 added `sdk.paths`** (extra SDK roots to search, e.g. a repo-local `.dotnet`) **and `sdk.errorMessage`** (a
  custom text for the "not found" failure).
- **`global.json` accepts comments**, so it is not strict JSON: `jq` may reject it. Ask `dotnet --version` instead.
- In CI, `actions/setup-dotnet` with `global-json-file: global.json` installs exactly the pinned SDK.

## 7. Runtime Selection (Running an App)

The build writes the TFM's runtime version into `<app>.runtimeconfig.json` (`net10.0` → `"version": "10.0.0"`, the minimum).
At startup the host picks an installed runtime by the `RollForward` policy:

| `RollForward`         | Picks                                                                                 |
|:----------------------|:--------------------------------------------------------------------------------------|
| `Minor` (the default) | the latest patch of the requested `major.minor`; if missing, of the next higher minor |
| `LatestPatch`         | the latest patch of the requested `major.minor` only                                  |
| `Major`               | like `Minor`; if no runtime of that major exists, the next higher major               |
| `LatestMinor`         | the highest minor (and its latest patch) of the requested major                       |
| `LatestMajor`         | the highest installed runtime of any version                                          |
| `Disable`             | the exact version only                                                                |

- **Every policy except `Disable` takes the latest patch**, so a `net10.0` test project runs on `10.0.15` here, whichever SDK
  built it.
- **A `net10.0` app does not run on runtime 11.0 by default.** Set `<RollForward>Major</RollForward>` in the project,
  `DOTNET_ROLL_FORWARD=Major`, or `dotnet --roll-forward Major app.dll`.
- A self-contained app carries its runtime: no selection happens.

## 8. What the SDK Version Decides

The SDK version is more than a build tool version. It decides:

- **the MSBuild, Roslyn, and NuGet versions**: a new band can bring new analyzers, warnings, and restore behavior;
- **the default C# version** (`LangVersion`), through the channel;
- **the versions of implicit package references** (e.g. `Microsoft.NET.ILLink.Tasks`) and of the targeting packs, which end
  up in `packages.lock.json`. A different SDK on a workstation than in CI changes the lock file, and CI's locked-mode restore
  fails with `NU1004`. This is why the vm2 repos pin the exact SDK with `"rollForward": "disable"` (see
  [CONVENTIONS.md — .NET SDKs](../../.github/CONVENTIONS.md#net-sdks)).
- **the highest TFM it can target**: an SDK can target its own channel and every older one, never a newer one (`NETSDK1045`).

## 9. `Directory.Build.props` and the `*.csproj`

Import order, which decides who overrides whom:

1. `Directory.Build.props`: the **first** one found going up from the project's directory; imported by the SDK's
   `Microsoft.Common.props`, **before** the project body. To chain to a parent one, import it explicitly:
   `<Import Project="$([MSBuild]::GetPathOfFileAbove('Directory.Build.props', '$(MSBuildThisFileDirectory)../'))" />`.
1. `Directory.Packages.props`: the package versions for Central Package Management (`ManagePackageVersionsCentrally`).
1. the `*.csproj` body: a property set here **overrides** `Directory.Build.props`.
1. `Directory.Build.targets`: imported **after** the project body; for values computed from the project's own properties.

The version-related properties:

| Property                                                 | Controls                                                         | vm2                                    |
|:---------------------------------------------------------|:-----------------------------------------------------------------|:---------------------------------------|
| `<Project Sdk="Microsoft.NET.Sdk">`                      | the MSBuild project SDK; its version is the selected .NET SDK's  | `Microsoft.NET.Sdk`                    |
| `TargetFramework` / `TargetFrameworks`                   | one TFM / several TFMs (`;`-separated, builds each)              | `net10.0`, in `Directory.Build.props`  |
| `LangVersion`                                            | the C# version; by default from the TFM (`net10.0` → C# 14)      | `latest`, in `Directory.Build.props`   |
| `RollForward`                                            | the runtime roll-forward policy of an app (§7)                   | not set                                |
| `RuntimeFrameworkVersion`                                | pins the runtime version; rarely right, prefer `RollForward`     | not set                                |
| `RuntimeIdentifier` / `RuntimeIdentifiers`               | one RID / the RIDs to restore for (§11)                          | not set (portable output)              |
| `SelfContained`, `PublishAot`, `PublishTrimmed`          | how the app is deployed                                          | not set                                |
| `Version`, `VersionPrefix`, `VersionSuffix`              | the product version                                              | set by MinVer from the git tag         |
| `PackageVersion`                                         | the NuGet package version (defaults to `Version`)                | set by MinVer                          |
| `AssemblyVersion`, `FileVersion`, `InformationalVersion` | the assembly attributes                                          | set by MinVer (`Major.0.0.0`, ...)     |

- **`LangVersion` `latest` follows the compiler, not the TFM**: it means the newest C# version the selected SDK's Roslyn
  knows. The default (no `LangVersion`) follows the TFM. Within one channel the two agree; they differ when a newer SDK
  builds an older TFM.

### Who Sets the TFM and the RID

In vm2, `Directory.Build.props` is the single source of truth for the TFM (`net10.0`) and deliberately sets no RID (see
[CONVENTIONS.md — Build Configuration](../../.github/CONVENTIONS.md#build-configuration-tfms-rids-and-preprocessor-symbols)).
It stays the source of truth only as long as nothing stronger sets the same property:

| Precedence  | Source                                                      | Example                                       |
|:------------|:------------------------------------------------------------|:----------------------------------------------|
| 1 (wins)    | global properties: the command line                         | `-f net9.0`, `-r linux-x64`, `-p:X=…`         |
| 2           | the `*.csproj` body                                         | `<RuntimeIdentifier>linux-x64</…>`            |
| 3           | `Directory.Build.props`                                     | `<TargetFramework>net10.0</TargetFramework>`  |
| 4           | the SDK defaults                                            | no RID: portable output                       |

Verified with SDK 10.0.404:

1. **A global property cannot be reassigned.** `dotnet msbuild -getProperty:TargetFramework -p:TargetFramework=net9.0`
   prints `net9.0`, although `Directory.Build.props` sets `net10.0`: MSBuild ignores every assignment to a global property
   during evaluation (unless a project lists it in `TreatAsLocalProperty`). `-f` and `-r` are global properties too.
1. **`Directory.Build.props` is read before the project body**, so it sees only its own values and the global ones. A
   `*.csproj` with `<RuntimeIdentifier>linux-x64</RuntimeIdentifier>` ends up with that RID, but a property in
   `Directory.Build.props` that reads `$(RuntimeIdentifier)` sees it empty. Logic that depends on a project's TFM or RID
   belongs in `Directory.Build.targets`.
1. **`TargetFrameworks` in a `*.csproj` is silently ignored while `Directory.Build.props` sets `TargetFramework`.** The SDK
   multi-targets only when `TargetFramework` is empty, so the project builds `net10.0` alone, with no error and no
   warning. To multi-target, clear the inherited value in the project:

    ```xml
    <PropertyGroup>
        <TargetFramework></TargetFramework>             <!-- clear the value from Directory.Build.props -->
        <TargetFrameworks>net9.0;net10.0</TargetFrameworks>
    </PropertyGroup>
    ```

1. **`-f` and `-r` must reach the restore too.** After a plain `dotnet restore`, `dotnet build --no-restore -f net9.0`
   fails with `NETSDK1005`, and `dotnet build --no-restore -r linux-x64` with `NETSDK1047`: the restored assets
   (`project.assets.json`) have no entry for that TFM or RID. Pass the same `-f`/`-r` to `dotnet restore`, or list the
   RIDs in `RuntimeIdentifiers` so that every restore includes them. This is why the CLI escape valves are all-or-nothing:
   an override applied to the build but not to the restore fails.
1. **No RID is needed until something is published natively.** `IsAotCompatible`, which `Directory.Build.props` sets for
   the product projects, only enables the trimming and AOT analyzers on portable output. A RID becomes necessary with
   `PublishAot`, `SelfContained`, or single-file publishing.

## 10. Target Framework Moniker (TFM)

| TFM               | Meaning                                                                      |
|:------------------|:-----------------------------------------------------------------------------|
| `net10.0`         | .NET 10, any OS (the vm2 default)                                            |
| `net10.0-windows` | .NET 10 with Windows-only APIs (WinForms, WPF); also `-android`, `-ios`, ... |
| `netstandard2.0`  | the API contract for libraries that must also load on .NET Framework         |
| `net48`           | .NET Framework 4.8                                                           |

- **The TFM names a channel, never a patch**: `net10.0` compiles against the `10.0` reference assemblies and runs on any
  `10.0.x` runtime (§7).
- Each TFM defines preprocessor symbols: `NET10_0`, `NET10_0_OR_GREATER`, `NET9_0_OR_GREATER`, ..., `NET`, `NETCOREAPP`.
- Multi-targeting (`<TargetFrameworks>net9.0;net10.0</TargetFrameworks>`) builds once per TFM; testing an older TFM needs
  its runtime installed (or a roll-forward). Output folders then include the TFM. In vm2 the project must also clear
  `TargetFramework`, or the list is ignored (see [Who Sets the TFM and the RID](#who-sets-the-tfm-and-the-rid)).

## 11. Runtime Identifier (RID)

Format `<os>[-<libc>]-<arch>`: `linux-x64`, `linux-arm64`, `linux-musl-x64` (Alpine), `win-x64`, `win-arm64`, `osx-x64`,
`osx-arm64`.

- **No RID = portable, framework-dependent output** that runs on any OS with the runtime. This is the vm2 default.
- **A RID is required** for self-contained deployment, Native AOT, single-file, ReadyToRun, and RID-specific native assets.
- **Since .NET 8, only portable RIDs** (no distro versions like `ubuntu.22.04-x64`), and **a RID no longer implies
  `SelfContained`**: set it explicitly.
- A RID adds a level to the output: `bin/Release/net10.0/linux-x64/`, or the artifacts pivot `release_linux-x64`.
- The RID is per target OS and architecture, so with AOT it follows the CI runner (`ubuntu-latest` → `linux-x64`); see
  [CONVENTIONS.md — Build Configuration](../../.github/CONVENTIONS.md#build-configuration-tfms-rids-and-preprocessor-symbols).

## 12. Things That Bite

1. **`dotnet` reads `global.json` from the current directory, not from the project argument.** `dotnet build ../other/x.slnx`
   uses this directory's SDK. Run it as `(cd ../other && dotnet build x.slnx)`.
1. **`latest-sdk` is the highest band only.** A repo on band `4xx` gets nothing from a `5xx` release in `latest-sdk`; look
   for its own band's latest patch in `<channel>/releases.json` (§4).
1. **A band change is not a patch**: `10.0.3xx` → `10.0.4xx` brings a new MSBuild, Roslyn, and NuGet, so expect new warnings
   (with `TreatWarningsAsErrors`, new errors) and lock-file changes.
1. **The default `rollForward` (`patch`) is not "exact".** With the pinned SDK missing, it silently takes another patch, and
   `packages.lock.json` can change. `disable` makes the mismatch fail early.
1. **`dotnet --list-sdks` succeeds in a directory where `dotnet --version` fails**: the list ignores `global.json`.
1. **Installing an SDK can change what other repos run**: a directory without `global.json` now uses the new SDK, and every
   app rolls forward to the new runtime patch.
1. **A `TargetFrameworks` list next to an inherited `TargetFramework` builds one TFM**, silently (§9).
1. **Two `dotnet` roots** (`/usr/bin/dotnet` from apt and `~/.dotnet`): each lists only its own SDKs. `which dotnet` decides
   which one you see.

## References

- [.NET releases and support](https://learn.microsoft.com/dotnet/core/releases-and-support) — Microsoft Learn
- [Overview of how .NET is versioned](https://learn.microsoft.com/dotnet/core/versions/) — Microsoft Learn
- [Select the .NET version to use](https://learn.microsoft.com/dotnet/core/versions/selection) — Microsoft Learn
- [global.json overview](https://learn.microsoft.com/dotnet/core/tools/global-json) — Microsoft Learn
- [Runtime configuration options: roll forward](https://learn.microsoft.com/dotnet/core/runtime-config/#runtimeconfigjson) —
  Microsoft Learn
- [Target frameworks in SDK-style projects](https://learn.microsoft.com/dotnet/standard/frameworks) — Microsoft Learn
- [.NET RID catalog](https://learn.microsoft.com/dotnet/core/rid-catalog) — Microsoft Learn
- [Customize your build by directory](https://learn.microsoft.com/visualstudio/msbuild/customize-by-directory) — Microsoft Learn
- [Central Package Management](https://learn.microsoft.com/nuget/consume-packages/central-package-management) — Microsoft Learn
- [C# language versioning](https://learn.microsoft.com/dotnet/csharp/language-reference/configure-language-version) —
  Microsoft Learn
- [dotnet/core release notes and metadata](https://github.com/dotnet/core/tree/main/release-notes) — .NET Foundation
- [.NET release metadata index](https://builds.dotnet.microsoft.com/dotnet/release-metadata/releases-index.json) — Microsoft
