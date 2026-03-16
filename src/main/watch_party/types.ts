export interface MediaItem {
  readonly id: string,
  readonly title: string,
  readonly description: string,
  readonly createdAt: string,
  readonly updatedAt: string,
  readonly videoContentType: string,
  readonly videoOriginalName: string,
  readonly videoSize: number,
  readonly videoUrl: string,
  readonly subtitleOriginalName: string | null,
  readonly subtitleUrl: string | null
}

export interface PartyParticipant {
  readonly clientId: string,
  readonly displayName: string,
  readonly joinedAt: string
}

export interface PartyPlaybackState {
  readonly paused: boolean,
  readonly currentTime: number,
  readonly updatedAt: number,
  readonly lastAction: string,
  readonly lastActionBy: string | null
}

export interface PartyState {
  readonly id: string,
  readonly createdAt: string,
  readonly updatedAt: string,
  readonly media: MediaItem,
  readonly playback: PartyPlaybackState,
  readonly participants: ReadonlyArray<PartyParticipant>
}

export interface JoinedParty {
  readonly clientId: string,
  readonly party: PartyState
}
