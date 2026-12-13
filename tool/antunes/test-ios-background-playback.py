#!/usr/bin/python3
"""Static contracts for the shared player. Not a device or timing test."""
import sys
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[2]
p = root / 'Sources/Kumone/Core/Player'
s = (p/'PlayerServiceIOS.swift').read_text()
n = (p/'NowPlayingManager.swift').read_text()
f = (p/'FLACFilePlayer.swift').read_text()


def section(a, b):
    i = s.index(a)
    return s[i:s.index(b, i + len(a))]

o = section('private func installOfficialPlayback','private func installCustomStream')
b = section('private func beginBackgroundTransitionTask','private func endBackgroundTransitionTask')
a = section('private func installResolvedAsset','private func handleItemFailure')
l = section('private func loadAudioTrack','private func usesRadioLyrics')
checks = {
    'official-shared': 'await installResolvedAsset' in o and 'AVPlayerItem(asset:' not in o,
    'transition': 'backgroundTransitionTask == .invalid' in b and 'Task { @MainActor' not in b and '.playing' in a and 'endBackgroundTransitionTask()' in a,
    'failure': '.failedToPlayToEndTimeNotification' in a and 'engine.currentItem === item' in a,
    'stall': '.waitingToPlayAtSpecifiedRate' in a and '.playbackStalledNotification' in a and 'Task.sleep' in a and 'URLError(.timedOut)' in a and 'stallTask?.cancel()' in s,
    'probe': 'withTaskGroup' not in l and 'timeout' in l and 'loadTracks' in l,
    'now-playing': s.count('sampleElapsed(seconds')==2 and 'func sampleElapsed' in n,
    'flac-release': f.count('[weak self, weak session]')==6 and f.count('let session, self.streamSession === session')==6,
    'cancel': 'cancelStallCheck()' in section('func pause()', 'func next()') and 'stopObservingItem()' in section('private func startPlaying(', 'private func matchActiveOfficial('),
    'bounded-retry': 'itemRetryGeneration != generation' in section('if failedDirectCustom {', 'if failedSharedAudio {'),
    'failure-limit': 'private func reportUnplayable' not in s and 'consecutiveFailures < 5' in s and 'advancingAfterFailure = true' in s,
}
print(' '.join(f'{key}={int(ok)}' for key, ok in checks.items()))
sys.exit(not all(checks.values()))
