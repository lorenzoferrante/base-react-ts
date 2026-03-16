import { currentPlaybackTime, formatDuration, shouldCorrectPlayback } from '../playbackSync'

describe('playbackSync', () => {
  it('should keep paused playback time stable', () => {
    expect(currentPlaybackTime({
      paused: true,
      currentTime: 12.3,
      updatedAt: 1000,
      lastAction: 'pause',
      lastActionBy: 'Mia'
    }, 7000)).toBe(12.3)
  })

  it('should advance playback while playing', () => {
    expect(currentPlaybackTime({
      paused: false,
      currentTime: 4,
      updatedAt: 1000,
      lastAction: 'play',
      lastActionBy: 'Mia'
    }, 4500)).toBeCloseTo(7.5, 3)
  })

  it('should detect drift that needs a correction', () => {
    expect(shouldCorrectPlayback(10, 10.95)).toBe(true)
    expect(shouldCorrectPlayback(10, 10.3)).toBe(false)
  })

  it('should format durations for the room summary', () => {
    expect(formatDuration(65)).toBe('1:05')
    expect(formatDuration(3661)).toBe('1:01:01')
  })
})
