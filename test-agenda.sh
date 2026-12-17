#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .build/module-cache
SDK="${WINDOW_NEST_SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk}"
[[ -d "$SDK" ]] || SDK="$(xcrun --show-sdk-path)"
xcrun swiftc -sdk "$SDK" -module-cache-path "$PWD/.build/module-cache" Sources/LiquidTabs.swift Sources/{PrivateStorage,AgendaPaper,AgendaStore,AgendaCalendar,AgendaParser,AgendaView}.swift Tests/Agenda/main.swift -o .build/testAgenda
.build/testAgenda
