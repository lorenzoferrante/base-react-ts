import { JoinedParty, MediaItem, PartyState } from './types'

const DISPLAY_NAME_KEY = 'watch-party-display-name'

function shouldUseSameOriginApi(): boolean {
  return ENV.apiHost === 'http://localhost'
}

function buildApiUrl(endpoint: string): string {
  if (!ENV.apiHost || shouldUseSameOriginApi()) {
    return endpoint
  }

  return `${ENV.apiHost}${ENV.apiPort ? `:${ENV.apiPort}` : ''}${endpoint}`
}

function withAbsoluteMediaUrls(media: MediaItem): MediaItem {
  return {
    ...media,
    subtitleUrl: media.subtitleUrl
      ? buildApiUrl(media.subtitleUrl)
      : null,
    videoUrl: buildApiUrl(media.videoUrl)
  }
}

function withAbsolutePartyMedia(party: PartyState): PartyState {
  return {
    ...party,
    media: withAbsoluteMediaUrls(party.media)
  }
}

async function readJson<T>(response: Response): Promise<T> {
  const payload = await response.json()
  if (!response.ok) {
    throw new Error(payload.error || 'Request failed.')
  }
  return payload
}

export function getInviteUrl(partyId: string): string {
  return `${window.location.origin}/party/${partyId}`
}

export function getStoredDisplayName(): string {
  try {
    return window.localStorage.getItem(DISPLAY_NAME_KEY) || ''
  }
  catch (_error) {
    return ''
  }
}

export function storeDisplayName(displayName: string): void {
  try {
    window.localStorage.setItem(DISPLAY_NAME_KEY, displayName)
  }
  catch (_error) {
  }
}

export async function fetchMediaLibrary(): Promise<ReadonlyArray<MediaItem>> {
  const response = await window.fetch(buildApiUrl('/api/media'))
  const payload = await readJson<{ media: ReadonlyArray<MediaItem> }>(response)
  return payload.media.map(withAbsoluteMediaUrls)
}

export async function uploadMedia(formData: FormData): Promise<MediaItem> {
  const response = await window.fetch(buildApiUrl('/api/media'), {
    body: formData,
    method: 'POST'
  })
  const payload = await readJson<{ media: MediaItem }>(response)
  return withAbsoluteMediaUrls(payload.media)
}

export async function uploadSubtitle(mediaId: string, subtitleFile: File): Promise<MediaItem> {
  const formData = new FormData()
  formData.append('subtitle', subtitleFile)
  const response = await window.fetch(buildApiUrl(`/api/media/${mediaId}/subtitle`), {
    body: formData,
    method: 'POST'
  })
  const payload = await readJson<{ media: MediaItem }>(response)
  return withAbsoluteMediaUrls(payload.media)
}

export async function removeMedia(mediaId: string): Promise<void> {
  const response = await window.fetch(buildApiUrl(`/api/media/${mediaId}`), {
    method: 'DELETE'
  })
  if (!response.ok) {
    const payload = await response.json()
    throw new Error(payload.error || 'Unable to delete media.')
  }
}

export async function createWatchParty(mediaId: string): Promise<PartyState> {
  const response = await window.fetch(buildApiUrl('/api/parties'), {
    body: JSON.stringify({ mediaId }),
    headers: {
      'Content-Type': 'application/json'
    },
    method: 'POST'
  })
  const payload = await readJson<{ party: PartyState }>(response)
  return withAbsolutePartyMedia(payload.party)
}

export async function joinWatchParty(partyId: string, displayName: string): Promise<JoinedParty> {
  const response = await window.fetch(buildApiUrl(`/api/parties/${partyId}/join`), {
    body: JSON.stringify({ displayName }),
    headers: {
      'Content-Type': 'application/json'
    },
    method: 'POST'
  })
  const payload = await readJson<JoinedParty>(response)
  return {
    ...payload,
    party: withAbsolutePartyMedia(payload.party)
  }
}

export async function sendPlaybackControl(
  partyId: string,
  clientId: string,
  action: string,
  currentTime: number,
  paused: boolean
): Promise<PartyState> {
  const response = await window.fetch(buildApiUrl(`/api/parties/${partyId}/control`), {
    body: JSON.stringify({
      action,
      clientId,
      currentTime,
      paused
    }),
    headers: {
      'Content-Type': 'application/json'
    },
    method: 'POST'
  })
  const payload = await readJson<{ party: PartyState }>(response)
  return withAbsolutePartyMedia(payload.party)
}

export function openPartyStream(
  partyId: string,
  clientId: string,
  onMessage: (party: PartyState) => void,
  onError: (isClosed: boolean) => void,
  onOpen: () => void = () => {}
): EventSource {
  const source = new EventSource(buildApiUrl(`/api/parties/${partyId}/events?clientId=${encodeURIComponent(clientId)}`))
  source.onopen = () => {
    onOpen()
  }
  source.onmessage = event => {
    const party = withAbsolutePartyMedia(JSON.parse(event.data))
    onMessage(party)
  }
  source.onerror = () => {
    onError(source.readyState === EventSource.CLOSED)
  }
  return source
}
