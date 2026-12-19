#!/bin/bash
set -eu

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT

swiftc -swift-version 6 -warnings-as-errors audio-priority/Models/AudioDevice.swift audio-priority/Services/{AudioDeviceService,PriorityManager}.swift audio-priority/Views/{DeviceListView,LiquidGlassStyles,SwitchNotice}.swift Tests/main.swift -o "$workdir/tests"
"$workdir/tests"
