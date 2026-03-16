const {
  applyControl,
  connectPartyStream,
  createParty,
  getPartyState,
  joinParty
} = require('../../../../server/partyStore')

const DISCONNECT_GRACE_MS = 1000 * 60 * 5

function createResponseMock() {
  const handlers = {}

  return {
    handlers,
    on: jest.fn((eventName, handler) => {
      handlers[eventName] = handler
    }),
    write: jest.fn()
  }
}

describe('partyStore reconnect handling', () => {
  beforeEach(() => {
    jest.useFakeTimers()
  })

  afterEach(() => {
    jest.clearAllTimers()
    jest.useRealTimers()
  })

  it('should preserve a participant across a transient stream disconnect', () => {
    const party = createParty({
      id: 'movie-1',
      title: 'Movie night'
    })
    const joinedParty = joinParty(party.id, 'Mia')
    const firstResponse = createResponseMock()

    connectPartyStream(party.id, joinedParty.clientId, firstResponse)
    firstResponse.handlers.close()

    const secondResponse = createResponseMock()
    expect(connectPartyStream(party.id, joinedParty.clientId, secondResponse)).not.toBeNull()

    jest.advanceTimersByTime(DISCONNECT_GRACE_MS + 1000)

    expect(getPartyState(party.id).participants).toHaveLength(1)
    expect(applyControl(party.id, joinedParty.clientId, 'pause', 12, true)).not.toBeNull()
  })

  it('should remove a disconnected participant after the grace period expires', () => {
    const party = createParty({
      id: 'movie-2',
      title: 'Late show'
    })
    const joinedParty = joinParty(party.id, 'Noah')
    const response = createResponseMock()

    connectPartyStream(party.id, joinedParty.clientId, response)
    response.handlers.close()
    jest.advanceTimersByTime(DISCONNECT_GRACE_MS + 1000)

    expect(getPartyState(party.id).participants).toHaveLength(0)
    expect(connectPartyStream(party.id, joinedParty.clientId, createResponseMock())).toBeNull()
  })
})
