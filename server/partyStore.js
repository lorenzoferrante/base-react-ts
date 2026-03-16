const { randomUUID } = require('crypto')

const PARTY_TTL_MS = 1000 * 60 * 60 * 12
const PING_INTERVAL_MS = 15000
const DISCONNECT_GRACE_MS = 1000 * 60

const parties = new Map()

function sanitizeDisplayName(displayName) {
  const normalized = String(displayName || '').trim()
  return normalized.length > 0
    ? normalized.slice(0, 40)
    : 'Guest'
}

function serializeParty(party) {
  return {
    id: party.id,
    createdAt: party.createdAt,
    updatedAt: party.updatedAt,
    media: party.media,
    playback: {
      paused: party.playback.paused,
      currentTime: party.playback.currentTime,
      updatedAt: party.playback.updatedAt,
      lastAction: party.playback.lastAction,
      lastActionBy: party.playback.lastActionBy
    },
    participants: Array.from(party.participants.values())
      .sort((left, right) => left.joinedAt.localeCompare(right.joinedAt))
      .map(participant => ({
        clientId: participant.clientId,
        displayName: participant.displayName,
        joinedAt: participant.joinedAt
      }))
  }
}

function publishState(party) {
  const payload = `data: ${JSON.stringify(serializeParty(party))}\n\n`
  for (const stream of party.streams.values()) {
    stream.write(payload)
  }
}

function touchParty(party) {
  party.updatedAt = new Date().toISOString()
}

function clearDisconnectTimer(participant) {
  if (!participant || !participant.__disconnectTimer) {
    return
  }

  clearTimeout(participant.__disconnectTimer)
  participant.__disconnectTimer = null
}

function clearStreamConnection(stream, endResponse = false) {
  if (!stream) {
    return
  }

  clearInterval(stream.__pingTimer)
  stream.__pingTimer = null

  if (endResponse && typeof stream.end === 'function' && !stream.writableEnded) {
    stream.end()
  }
}

function scheduleParticipantRemoval(party, clientId) {
  const participant = party.participants.get(clientId)
  if (!participant) {
    return
  }

  clearDisconnectTimer(participant)
  participant.disconnectedAt = new Date().toISOString()
  participant.__disconnectTimer = setTimeout(() => {
    const activeParticipant = party.participants.get(clientId)
    if (!activeParticipant || party.streams.has(clientId)) {
      return
    }

    clearDisconnectTimer(activeParticipant)
    party.participants.delete(clientId)
    touchParty(party)
    publishState(party)
  }, DISCONNECT_GRACE_MS)
}

function pruneParties() {
  const now = Date.now()
  for (const [partyId, party] of parties.entries()) {
    const ageMs = now - Date.parse(party.updatedAt)
    if (party.streams.size === 0 && ageMs > PARTY_TTL_MS) {
      for (const participant of party.participants.values()) {
        clearDisconnectTimer(participant)
      }
      parties.delete(partyId)
    }
  }
}

function createParty(media) {
  pruneParties()
  const createdAt = new Date().toISOString()
  const party = {
    id: randomUUID(),
    createdAt,
    updatedAt: createdAt,
    media,
    playback: {
      paused: true,
      currentTime: 0,
      updatedAt: Date.now(),
      lastAction: 'pause',
      lastActionBy: null
    },
    participants: new Map(),
    streams: new Map()
  }
  parties.set(party.id, party)
  return serializeParty(party)
}

function getParty(partyId) {
  pruneParties()
  return parties.get(partyId) || null
}

function getPartyState(partyId) {
  const party = getParty(partyId)
  return party
    ? serializeParty(party)
    : null
}

function hasActivePartyForMedia(mediaId) {
  pruneParties()
  for (const party of parties.values()) {
    if (party.media.id === mediaId) {
      return true
    }
  }
  return false
}

function joinParty(partyId, displayName) {
  const party = getParty(partyId)
  if (!party) {
    return null
  }

  const participant = {
    clientId: randomUUID(),
    displayName: sanitizeDisplayName(displayName),
    joinedAt: new Date().toISOString(),
    disconnectedAt: null,
    __disconnectTimer: null
  }
  party.participants.set(participant.clientId, participant)
  touchParty(party)
  publishState(party)

  return {
    clientId: participant.clientId,
    party: serializeParty(party)
  }
}

function disconnectClient(party, clientId, stream) {
  const participant = party.participants.get(clientId)
  if (!participant) {
    return
  }

  const currentStream = party.streams.get(clientId)
  if (stream && currentStream !== stream) {
    return
  }

  if (currentStream) {
    party.streams.delete(clientId)
    clearStreamConnection(currentStream)
  }

  clearDisconnectTimer(participant)
  scheduleParticipantRemoval(party, clientId)
  touchParty(party)
}

function leaveParty(partyId, clientId) {
  const party = getParty(partyId)
  if (!party) {
    return null
  }

  const participant = party.participants.get(clientId)
  if (!participant) {
    return null
  }

  const currentStream = party.streams.get(clientId)
  if (currentStream) {
    party.streams.delete(clientId)
    clearStreamConnection(currentStream, true)
  }

  clearDisconnectTimer(participant)
  party.participants.delete(clientId)
  touchParty(party)
  publishState(party)
  return serializeParty(party)
}

function connectPartyStream(partyId, clientId, response) {
  const party = getParty(partyId)
  const participant = party
    ? party.participants.get(clientId)
    : null
  if (!party || !participant) {
    return null
  }

  clearDisconnectTimer(participant)
  participant.disconnectedAt = null

  const previousStream = party.streams.get(clientId)
  if (previousStream) {
    party.streams.delete(clientId)
    clearStreamConnection(previousStream, true)
  }

  response.__pingTimer = setInterval(() => {
    response.write(': ping\n\n')
  }, PING_INTERVAL_MS)

  party.streams.set(clientId, response)
  touchParty(party)

  response.on('close', () => {
    disconnectClient(party, clientId, response)
  })

  return serializeParty(party)
}

function applyControl(partyId, clientId, action, currentTime, paused) {
  const party = getParty(partyId)
  if (!party || !party.participants.has(clientId)) {
    return null
  }

  const participant = party.participants.get(clientId)
  const nextTime = Number.isFinite(currentTime) && currentTime >= 0
    ? currentTime
    : party.playback.currentTime

  if (action === 'play') {
    party.playback.paused = false
  }
  else if (action === 'pause') {
    party.playback.paused = true
  }
  else if (action === 'seek' && typeof paused === 'boolean') {
    party.playback.paused = paused
  }
  else if (action !== 'seek') {
    throw new Error('Unsupported playback action.')
  }

  party.playback.currentTime = nextTime
  party.playback.updatedAt = Date.now()
  party.playback.lastAction = action
  party.playback.lastActionBy = participant.displayName
  touchParty(party)
  publishState(party)
  return serializeParty(party)
}

module.exports = {
  applyControl,
  connectPartyStream,
  createParty,
  getPartyState,
  hasActivePartyForMedia,
  joinParty,
  leaveParty
}
