#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT="$PROJECT_ROOT/.build/RemotePhoneLinkSelfTests"

cd "$PROJECT_ROOT"
mkdir -p "$PROJECT_ROOT/.build"

swiftc -parse-as-library \
  -target arm64-apple-macosx14.0 \
  Sources/RemotePhoneLink/Models/DeviceDescriptor.swift \
  Sources/RemotePhoneLink/Models/ControlInputMode.swift \
  Sources/RemotePhoneLink/Models/KnownDevice.swift \
  Sources/RemotePhoneLink/Models/ConnectionState.swift \
  Sources/RemotePhoneLink/Models/StreamProfile.swift \
  Sources/RemotePhoneLink/Models/HostPairing.swift \
  Sources/RemotePhoneLink/Models/AuthenticatedHostDevice.swift \
  Sources/RemotePhoneLink/Models/HostControlRailLayout.swift \
  Sources/RemotePhoneLink/Models/HostControlPresentation.swift \
  Sources/RemotePhoneLink/Models/HostVideoGeometry.swift \
  Sources/RemotePhoneLink/Models/HostWorkspaceSelectionPolicy.swift \
  Sources/RemotePhoneLink/Models/DiagnosticEntry.swift \
  Sources/RemotePhoneLink/Support/AppLogger.swift \
  Sources/RemotePhoneLink/Support/DiagnosticReportBuilder.swift \
  Sources/RemotePhoneLink/Services/ADBOutputParser.swift \
  Sources/RemotePhoneLink/Services/ADBService.swift \
  Sources/RemotePhoneLink/Services/MirrorService.swift \
  Sources/RemotePhoneLink/Services/ProcessRunner.swift \
  Sources/RemotePhoneLink/Services/PINInputEncoder.swift \
  Sources/RemotePhoneLink/Services/HostPairingCrypto.swift \
  Sources/RemotePhoneLink/Services/HostSessionCrypto.swift \
  Sources/RemotePhoneLink/Services/HostBinaryVideoProtocol.swift \
  Sources/RemotePhoneLink/Services/HostBinaryAudioProtocol.swift \
  Sources/RemotePhoneLink/Services/HostLocalDiscoveryParser.swift \
  Sources/RemotePhoneLink/Services/HostUDPDiscovery.swift \
  Tests/H264RendererSelfTestStubs.swift \
  Sources/RemotePhoneLink/Services/H264SampleBufferRenderer.swift \
  Sources/RemotePhoneLink/Services/HostVideoFrameCoalescer.swift \
  Sources/RemotePhoneLink/Services/HostVideoHealthMonitor.swift \
  Sources/RemotePhoneLink/Services/HostVideoBitrateController.swift \
  Sources/RemotePhoneLink/Services/WirelessADBDiscovery.swift \
  Sources/RemotePhoneLink/Services/ToolRuntime.swift \
  Sources/RemotePhoneLink/Support/PrivacySanitizer.swift \
  Sources/RemotePhoneLink/Support/SettingsPrivacySummary.swift \
  Tests/SelfTestMain.swift \
  -o "$OUTPUT"

"$OUTPUT"
