#!/usr/bin/env bash

# Configure the Swift source roots and repository-owned tool overlays here.
# Keep this file in version control; the installer will never overwrite it.
SWIFT_TOOLS_SOURCE_PATHS=(
    App SafariWebExtension/Native
    Packages/DarkModeSafari/Sources Packages/DarkModeSafari/Tests
    Experiments/PreferenceContracts/Sources Experiments/PreferenceContracts/Tests Experiments/StoreKitAccess/Sources Experiments/StoreKitAccess/Tests Experiments/StoreKitAccess/XcodeHost
)
SWIFT_TOOLS_SWIFTFORMAT_CONFIG=''
SWIFT_TOOLS_SWIFTLINT_CONFIG=''

# Prefix Mint invocations with an optional repository-owned Xcode selector.
SWIFT_TOOLS_COMMAND_PREFIX=()
