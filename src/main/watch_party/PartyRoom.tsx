import * as React from 'react'
import { Link, useParams } from 'react-router-dom'

import {
  getInviteUrl,
  getStoredDisplayName,
  joinWatchParty,
  openPartyStream,
  sendPlaybackControl,
  storeDisplayName
} from './api'
import { currentPlaybackTime, formatDuration, shouldCorrectPlayback } from './playbackSync'
import { PartyState } from './types'

import styles from './WatchParty.css'

function createGuestName(): string {
  return `Guest ${Math.floor(Math.random() * 9000) + 1000}`
}

function formatDate(value: string): string {
  return new Date(value).toLocaleString()
}

const RECONNECTING_MESSAGE = 'Trying to reconnect to the room...'
const ROOM_TABS = [
  { id: 'overview', label: 'Overview' },
  { id: 'invite', label: 'Invite' },
  { id: 'details', label: 'Room details' },
  { id: 'participants', label: 'Participants' }
] as const

type RoomTab = typeof ROOM_TABS[number]['id']

export function PartyRoom(): React.ReactElement {
  const { partyId } = useParams<{ partyId: string }>()
  const storedName = getStoredDisplayName().trim()
  const [ displayName, setDisplayName ] = React.useState(storedName || createGuestName())
  const [ party, setParty ] = React.useState<PartyState | null>(null)
  const [ clientId, setClientId ] = React.useState('')
  const [ joining, setJoining ] = React.useState(false)
  const [ joinRequired, setJoinRequired ] = React.useState(storedName.length === 0)
  const [ errorMessage, setErrorMessage ] = React.useState('')
  const [ infoMessage, setInfoMessage ] = React.useState('')
  const [ copyMessage, setCopyMessage ] = React.useState('')
  const [ connected, setConnected ] = React.useState(false)
  const [ activeTab, setActiveTab ] = React.useState<RoomTab>('overview')

  const videoRef = React.useRef<HTMLVideoElement | null>(null)
  const streamRef = React.useRef<EventSource | null>(null)
  const partyRef = React.useRef<PartyState | null>(null)
  const clientIdRef = React.useRef('')
  const displayNameRef = React.useRef(displayName)
  const joiningRef = React.useRef(false)
  const suppressEventsRef = React.useRef(false)
  const releaseTimerRef = React.useRef<number | null>(null)

  const inviteUrl = getInviteUrl(partyId)

  function setPartyState(nextParty: PartyState): void {
    partyRef.current = nextParty
    setParty(nextParty)
  }

  function holdLocalEvents(): void {
    suppressEventsRef.current = true
    if (releaseTimerRef.current) {
      window.clearTimeout(releaseTimerRef.current)
    }
    releaseTimerRef.current = window.setTimeout(() => {
      suppressEventsRef.current = false
    }, 350)
  }

  const clearReconnectNotice = React.useCallback((): void => {
    setInfoMessage(currentMessage =>
      currentMessage === RECONNECTING_MESSAGE
        ? ''
        : currentMessage
    )
  }, [])

  const syncVideoToParty = React.useCallback(async (): Promise<void> => {
    const activeParty = partyRef.current
    const video = videoRef.current
    if (!activeParty || !video) {
      return
    }

    const targetTime = currentPlaybackTime(activeParty.playback)
    const shouldSeek = shouldCorrectPlayback(
      video.currentTime,
      targetTime,
      activeParty.playback.paused ? 0.35 : 0.8
    )
    const shouldPause = activeParty.playback.paused && !video.paused
    const shouldResume = !activeParty.playback.paused && video.paused

    if (!shouldSeek && !shouldPause && !shouldResume) {
      return
    }

    holdLocalEvents()

    if (shouldSeek) {
      video.currentTime = targetTime
    }

    if (shouldPause) {
      video.pause()
      setInfoMessage('')
      return
    }

    if (shouldResume) {
      try {
        await video.play()
        setInfoMessage('')
      }
      catch (_error) {
        setInfoMessage('Playback is synchronized, but this phone needs a tap on the video before it can resume.')
      }
    }
  }, [])

  const handleJoin = React.useCallback(async (requestedName: string): Promise<void> => {
    const nextDisplayName = requestedName.trim() || createGuestName()
    joiningRef.current = true
    setJoining(true)
    setErrorMessage('')
    setInfoMessage('')
    setCopyMessage('')

    try {
      storeDisplayName(nextDisplayName)
      displayNameRef.current = nextDisplayName
      setDisplayName(nextDisplayName)

      const joinedParty = await joinWatchParty(partyId, nextDisplayName)
      clientIdRef.current = joinedParty.clientId
      setClientId(joinedParty.clientId)
      setPartyState(joinedParty.party)
      setJoinRequired(false)
      setConnected(true)

      if (streamRef.current) {
        streamRef.current.close()
      }
      streamRef.current = openPartyStream(
        partyId,
        joinedParty.clientId,
        nextParty => {
          setConnected(true)
          clearReconnectNotice()
          setPartyState(nextParty)
        },
        isClosed => {
          setConnected(false)
          setInfoMessage(RECONNECTING_MESSAGE)
          if (isClosed && !joiningRef.current) {
            void handleJoin(displayNameRef.current)
          }
        },
        () => {
          setConnected(true)
          clearReconnectNotice()
        }
      )
    }
    catch (error) {
      setErrorMessage(error.message)
    }
    finally {
      joiningRef.current = false
      setJoining(false)
    }
  }, [ clearReconnectNotice, partyId ])

  React.useEffect(() => {
    if (storedName.length > 0) {
      void handleJoin(storedName)
    }
  }, [ handleJoin, storedName ])

  React.useEffect(() => {
    document.body.classList.add(styles.watchPartyBody)

    return () => {
      document.body.classList.remove(styles.watchPartyBody)
    }
  }, [])

  React.useEffect(() => {
    displayNameRef.current = displayName
  }, [ displayName ])

  React.useEffect(() => {
    if (party) {
      void syncVideoToParty()
    }
  }, [ party, syncVideoToParty ])

  React.useEffect(() => {
    const timer = window.setInterval(() => {
      if (partyRef.current && !partyRef.current.playback.paused) {
        void syncVideoToParty()
      }
    }, 1500)

    return () => {
      if (releaseTimerRef.current) {
        window.clearTimeout(releaseTimerRef.current)
      }
      window.clearInterval(timer)
      if (streamRef.current) {
        streamRef.current.close()
      }
    }
  }, [ syncVideoToParty ])

  async function handlePlaybackAction(action: string): Promise<void> {
    if (suppressEventsRef.current || !clientIdRef.current || !videoRef.current) {
      return
    }

    try {
      setErrorMessage('')
      setPartyState(await sendPlaybackControl(
        partyId,
        clientIdRef.current,
        action,
        videoRef.current.currentTime,
        videoRef.current.paused
      ))
    }
    catch (error) {
      setErrorMessage(error.message)
    }
  }

  async function copyInviteLink(): Promise<void> {
    try {
      await navigator.clipboard.writeText(inviteUrl)
      setCopyMessage('Invite link copied.')
    }
    catch (_error) {
      setCopyMessage('Copy failed. Long-press the link and copy it manually.')
    }
  }

  if (joinRequired) {
    return (
      <div className={styles.page}>
        <section className={styles.section}>
          <Link to='/' className='button is-light'>Back to library</Link>
          <div className={styles.roomGate}>
            <div className={styles.roomGateCard}>
              <p className={styles.eyebrow}>Join party</p>
              <h1 className={styles.sectionTitle}>Enter this watch room</h1>
              <p className={styles.sectionBody}>
                Pick the name that other viewers in the session will see.
              </p>

              {errorMessage && (
                <div className={`${styles.banner} ${styles.errorBanner}`}>
                  {errorMessage}
                </div>
              )}

              <form onSubmit={event => {
                event.preventDefault()
                event.stopPropagation()
                void handleJoin(displayName)
              }}>
                <div className='field'>
                  <label className='label' htmlFor='party-display-name'>Display name</label>
                  <input
                    id='party-display-name'
                    className='input is-medium'
                    value={displayName}
                    maxLength={40}
                    onChange={event => setDisplayName(event.currentTarget.value)}
                  />
                </div>

                <button className='button is-primary is-medium' disabled={joining}>
                  {joining ? 'Joining...' : 'Join party'}
                </button>
              </form>
            </div>
          </div>
        </section>
      </div>
    )
  }

  return (
    <div className={styles.page}>
      <section className={`${styles.section} ${styles.roomSection}`}>
        <div className={styles.roomTopBar}>
          <Link to='/' className='button is-light'>Library</Link>
          <div className={styles.connectionPill}>
            {connected ? 'Live sync connected' : 'Reconnecting...'}
          </div>
        </div>

        {(errorMessage || infoMessage || copyMessage) && (
          <div className={`${styles.banner} ${errorMessage ? styles.errorBanner : styles.successBanner}`}>
            {errorMessage || infoMessage || copyMessage}
          </div>
        )}

        {!party && (
          <div className={styles.panel}>Joining party...</div>
        )}

        {party && (
          <React.Fragment>
            <div className={styles.roomLayout}>
              <div className={styles.playerColumn}>
                <div className={styles.playerShell}>
                  <video
                    key={`${party.media.id}-${party.media.subtitleUrl || 'no-subtitle'}`}
                    ref={videoRef}
                    className={styles.videoPlayer}
                    controls
                    playsInline
                    preload='metadata'
                    onLoadedMetadata={() => void syncVideoToParty()}
                    onPlay={() => void handlePlaybackAction('play')}
                    onPause={() => void handlePlaybackAction('pause')}
                    onSeeked={() => void handlePlaybackAction('seek')}
                  >
                    <source src={party.media.videoUrl} type={party.media.videoContentType} />
                    {party.media.subtitleUrl && (
                      <track
                        kind='subtitles'
                        srcLang='en'
                        label='Uploaded subtitles'
                        src={party.media.subtitleUrl}
                        default
                      />
                    )}
                  </video>
                </div>
                <div className={styles.tabSection}>
                  <div className={styles.tabList} role='tablist' aria-label='Watch party details'>
                    {ROOM_TABS.map(tab => (
                      <button
                        key={tab.id}
                        type='button'
                        role='tab'
                        id={`room-tab-${tab.id}`}
                        aria-controls={`room-panel-${tab.id}`}
                        aria-selected={activeTab === tab.id}
                        className={`${styles.tabButton} ${activeTab === tab.id ? styles.activeTabButton : ''}`}
                        onClick={() => setActiveTab(tab.id)}
                      >
                        {tab.label}
                        {tab.id === 'participants' && (
                          <span className={styles.tabBadge}>{party.participants.length}</span>
                        )}
                      </button>
                    ))}
                  </div>

                  <div
                    id={`room-panel-${activeTab}`}
                    role='tabpanel'
                    aria-labelledby={`room-tab-${activeTab}`}
                    className={`${styles.panel} ${styles.tabPanel}`}
                  >
                    {activeTab === 'overview' && (
                      <div className={styles.roomSummary}>
                        <div>
                          <p className={styles.eyebrow}>Now watching</p>
                          <h1 className={styles.sectionTitle}>{party.media.title}</h1>
                          <p className={styles.sectionBody}>
                            {party.media.description || 'No description provided for this media.'}
                          </p>
                        </div>

                        <div className={styles.statGrid}>
                          <div className={styles.statCard}>
                            <span className={styles.statLabel}>State</span>
                            <strong>{party.playback.paused ? 'Paused' : 'Playing'}</strong>
                          </div>
                          <div className={styles.statCard}>
                            <span className={styles.statLabel}>Position</span>
                            <strong>{formatDuration(currentPlaybackTime(party.playback))}</strong>
                          </div>
                          <div className={styles.statCard}>
                            <span className={styles.statLabel}>Last action</span>
                            <strong>{party.playback.lastActionBy ? `${party.playback.lastAction} by ${party.playback.lastActionBy}` : 'Waiting for playback'}</strong>
                          </div>
                        </div>
                      </div>
                    )}

                    {activeTab === 'invite' && (
                      <div>
                        <p className={styles.eyebrow}>Invite others</p>
                        <h2 className={styles.mediaTitle}>Share this public URL</h2>
                        <input className='input' readOnly value={inviteUrl} />
                        <div className={styles.actionsRow}>
                          <button className='button is-link is-light' onClick={() => void copyInviteLink()}>
                            Copy invite link
                          </button>
                        </div>
                      </div>
                    )}

                    {activeTab === 'details' && (
                      <div>
                        <p className={styles.eyebrow}>Room details</p>
                        <dl className={styles.detailList}>
                          <div>
                            <dt>Party ID</dt>
                            <dd>{party.id}</dd>
                          </div>
                          <div>
                            <dt>Joined as</dt>
                            <dd>{displayName}</dd>
                          </div>
                          <div>
                            <dt>Created</dt>
                            <dd>{formatDate(party.createdAt)}</dd>
                          </div>
                          <div>
                            <dt>Subtitle</dt>
                            <dd>{party.media.subtitleOriginalName || 'No subtitle uploaded'}</dd>
                          </div>
                        </dl>
                      </div>
                    )}

                    {activeTab === 'participants' && (
                      <div>
                        <div className={styles.sectionHeader}>
                          <div>
                            <p className={styles.eyebrow}>Participants</p>
                            <h2 className={styles.mediaTitle}>{party.participants.length} viewer{party.participants.length === 1 ? '' : 's'}</h2>
                          </div>
                        </div>

                        <ul className={styles.participantList}>
                          {party.participants.map(participant => (
                            <li key={participant.clientId} className={styles.participantItem}>
                              <div>
                                <strong>{participant.displayName}</strong>
                                <div className={styles.participantMeta}>Joined {formatDate(participant.joinedAt)}</div>
                              </div>
                              {participant.clientId === clientId && (
                                <span className='tag is-primary is-light'>You</span>
                              )}
                            </li>
                          ))}
                        </ul>
                      </div>
                    )}
                  </div>
                </div>
              </div>
            </div>
          </React.Fragment>
        )}
      </section>
    </div>
  )
}
