import { PartyPlaybackState } from './types'

export function currentPlaybackTime(playback: PartyPlaybackState, now = Date.now()): number {
  const baseTime = playback.currentTime < 0
    ? 0
    : playback.currentTime
  return playback.paused
    ? baseTime
    : baseTime + ((now - playback.updatedAt) / 1000)
}

export function shouldCorrectPlayback(videoTime: number, targetTime: number, threshold = 0.8): boolean {
  return Math.abs(videoTime - targetTime) > threshold
}

export function formatDuration(seconds: number): string {
  const safeSeconds = seconds < 0 || !Number.isFinite(seconds)
    ? 0
    : Math.floor(seconds)
  const hours = Math.floor(safeSeconds / 3600)
  const minutes = Math.floor((safeSeconds % 3600) / 60)
  const remainingSeconds = safeSeconds % 60
  if (hours > 0) {
    return `${hours}:${String(minutes).padStart(2, '0')}:${String(remainingSeconds).padStart(2, '0')}`
  }
  return `${minutes}:${String(remainingSeconds).padStart(2, '0')}`
}
