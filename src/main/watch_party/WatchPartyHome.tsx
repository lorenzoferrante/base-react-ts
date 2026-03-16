import * as React from 'react'
import { useHistory } from 'react-router-dom'

import {
  createWatchParty,
  fetchMediaLibrary,
  getStoredDisplayName,
  removeMedia,
  storeDisplayName,
  uploadMedia,
  uploadSubtitle
} from './api'
import { MediaItem } from './types'

import styles from './WatchParty.css'

function formatBytes(bytes: number): string {
  if (bytes < 1024) {
    return `${bytes} B`
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`
  }
  if (bytes < 1024 * 1024 * 1024) {
    return `${(bytes / (1024 * 1024)).toFixed(1)} MB`
  }
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`
}

function formatDate(value: string): string {
  return new Date(value).toLocaleString()
}

export function WatchPartyHome(): React.ReactElement {
  const history = useHistory()
  const [ mediaItems, setMediaItems ] = React.useState<ReadonlyArray<MediaItem>>([])
  const [ displayName, setDisplayName ] = React.useState(getStoredDisplayName())
  const [ loading, setLoading ] = React.useState(true)
  const [ submitting, setSubmitting ] = React.useState(false)
  const [ activeMediaId, setActiveMediaId ] = React.useState('')
  const [ errorMessage, setErrorMessage ] = React.useState('')
  const [ successMessage, setSuccessMessage ] = React.useState('')

  const refreshMediaLibrary = React.useCallback(async (): Promise<void> => {
    setLoading(true)
    setErrorMessage('')
    try {
      setMediaItems(await fetchMediaLibrary())
    }
    catch (error) {
      setErrorMessage(error.message)
    }
    finally {
      setLoading(false)
    }
  }, [])

  React.useEffect(() => {
    void refreshMediaLibrary()
  }, [ refreshMediaLibrary ])

  React.useEffect(() => {
    document.body.classList.add(styles.watchPartyBody)

    return () => {
      document.body.classList.remove(styles.watchPartyBody)
    }
  }, [])

  function updateDisplayName(nextName: string): void {
    setDisplayName(nextName)
    storeDisplayName(nextName)
  }

  async function handleUpload(event: React.FormEvent<HTMLFormElement>): Promise<void> {
    event.preventDefault()
    event.stopPropagation()

    const form = event.currentTarget
    const formData = new FormData(form)

    setSubmitting(true)
    setErrorMessage('')
    setSuccessMessage('')

    try {
      await uploadMedia(formData)
      form.reset()
      setSuccessMessage('Media uploaded successfully.')
      await refreshMediaLibrary()
    }
    catch (error) {
      setErrorMessage(error.message)
    }
    finally {
      setSubmitting(false)
    }
  }

  async function handleCreateParty(mediaId: string): Promise<void> {
    setActiveMediaId(mediaId)
    setErrorMessage('')
    setSuccessMessage('')

    try {
      const party = await createWatchParty(mediaId)
      history.push(`/party/${party.id}`)
    }
    catch (error) {
      setErrorMessage(error.message)
    }
    finally {
      setActiveMediaId('')
    }
  }

  async function handleDelete(mediaId: string): Promise<void> {
    if (!window.confirm('Delete this media from the server library?')) {
      return
    }

    setActiveMediaId(mediaId)
    setErrorMessage('')
    setSuccessMessage('')

    try {
      await removeMedia(mediaId)
      setSuccessMessage('Media deleted.')
      await refreshMediaLibrary()
    }
    catch (error) {
      setErrorMessage(error.message)
    }
    finally {
      setActiveMediaId('')
    }
  }

  async function handleSubtitleUpload(mediaId: string, event: React.FormEvent<HTMLFormElement>): Promise<void> {
    event.preventDefault()
    event.stopPropagation()

    const form = event.currentTarget
    const fileInput = form.elements.namedItem('subtitle') as HTMLInputElement
    const subtitleFile = fileInput.files && fileInput.files[0]
    if (!subtitleFile) {
      setErrorMessage('Pick a subtitle file first.')
      return
    }

    setActiveMediaId(mediaId)
    setErrorMessage('')
    setSuccessMessage('')

    try {
      await uploadSubtitle(mediaId, subtitleFile)
      form.reset()
      setSuccessMessage('Subtitle uploaded.')
      await refreshMediaLibrary()
    }
    catch (error) {
      setErrorMessage(error.message)
    }
    finally {
      setActiveMediaId('')
    }
  }

  return (
    <div className={styles.page}>
      <section className={styles.hero}>
        <div>
          <p className={styles.eyebrow}>Synchronized mobile watch parties</p>
          <h1 className={styles.title}>PookieParty</h1>
          <p className={styles.lead}>
            Upload browser-friendly videos and optional subtitle files to this server, then create a shareable party URL that keeps everyone in sync.
          </p>
        </div>
        <div className={styles.heroCard}>
          <label className='label' htmlFor='display-name'>Your display name</label>
          <input
            id='display-name'
            className='input is-medium'
            value={displayName}
            maxLength={40}
            placeholder='How other viewers will see you'
            onChange={event => updateDisplayName(event.currentTarget.value)}
          />
          <p className={styles.helperText}>
            This is saved locally on your device and reused when you open a party link.
          </p>
        </div>
      </section>

      {(errorMessage || successMessage) && (
        <div className={`${styles.banner} ${errorMessage ? styles.errorBanner : styles.successBanner}`}>
          {errorMessage || successMessage}
        </div>
      )}

      <section className={styles.section}>
        <div className={styles.sectionHeader}>
          <div>
            <h2 className={styles.sectionTitle}>Upload media to the server</h2>
            <p className={styles.sectionBody}>
              Recommended formats for reliable mobile playback are MP4, WebM, or Ogg. Subtitle uploads accept SRT or VTT.
            </p>
          </div>
        </div>

        <form className={styles.panel} onSubmit={handleUpload}>
          <div className={styles.fieldGrid}>
            <div className='field'>
              <label className='label' htmlFor='media-title'>Title</label>
              <input id='media-title' name='title' className='input' maxLength={80} placeholder='Movie or episode title' />
            </div>
            <div className='field'>
              <label className='label' htmlFor='media-description'>Description</label>
              <input id='media-description' name='description' className='input' maxLength={180} placeholder='Optional notes for your viewers' />
            </div>
          </div>

          <div className={styles.fieldGrid}>
            <div className='field'>
              <label className='label' htmlFor='video-file'>Video file</label>
              <input id='video-file' name='video' type='file' className='input' accept='.mp4,.m4v,.webm,.ogg,.ogv' required />
            </div>
            <div className='field'>
              <label className='label' htmlFor='subtitle-file'>Subtitle file</label>
              <input id='subtitle-file' name='subtitle' type='file' className='input' accept='.srt,.vtt' />
            </div>
          </div>

          <div className={styles.actionsRow}>
            <button className='button is-primary is-medium' disabled={submitting}>
              {submitting ? 'Uploading...' : 'Upload to library'}
            </button>
          </div>
        </form>
      </section>

      <section className={styles.section}>
        <div className={styles.sectionHeader}>
          <div>
            <h2 className={styles.sectionTitle}>Server media library</h2>
            <p className={styles.sectionBody}>
              Choose any uploaded title to launch a new synchronized watch session and share the public room URL with others.
            </p>
          </div>
          <button className='button is-light' disabled={loading} onClick={() => void refreshMediaLibrary()}>
            Refresh
          </button>
        </div>

        {loading && (
          <div className={styles.panel}>Loading library...</div>
        )}

        {!loading && mediaItems.length === 0 && (
          <div className={styles.panel}>
            No media uploaded yet. Add your first video above to start hosting watch parties.
          </div>
        )}

        <div className={styles.mediaGrid}>
          {mediaItems.map(media => (
            <article key={media.id} className={styles.mediaCard}>
              <div className={styles.mediaHeader}>
                <div>
                  <h3 className={styles.mediaTitle}>{media.title}</h3>
                  <p className={styles.mediaMeta}>
                    {formatBytes(media.videoSize)} • Updated {formatDate(media.updatedAt)}
                  </p>
                </div>
                <span className='tag is-dark is-medium'>{media.subtitleUrl ? 'Subtitles ready' : 'No subtitles'}</span>
              </div>

              <p className={styles.mediaDescription}>
                {media.description || 'No description provided.'}
              </p>

              <dl className={styles.detailList}>
                <div>
                  <dt>Video</dt>
                  <dd>{media.videoOriginalName}</dd>
                </div>
                <div>
                  <dt>Subtitle</dt>
                  <dd>{media.subtitleOriginalName || 'None uploaded yet'}</dd>
                </div>
              </dl>

              <div className={styles.cardActions}>
                <button
                  className='button is-primary'
                  disabled={activeMediaId === media.id}
                  onClick={() => void handleCreateParty(media.id)}
                >
                  {activeMediaId === media.id ? 'Starting...' : 'Create party'}
                </button>
                <button
                  className='button is-danger is-light'
                  disabled={activeMediaId === media.id}
                  onClick={() => void handleDelete(media.id)}
                >
                  Delete
                </button>
              </div>

              <form className={styles.inlineForm} onSubmit={event => void handleSubtitleUpload(media.id, event)}>
                <input name='subtitle' type='file' className='input' accept='.srt,.vtt' />
                <button className='button is-link is-light' disabled={activeMediaId === media.id}>
                  Replace subtitle
                </button>
              </form>
            </article>
          ))}
        </div>
      </section>
    </div>
  )
}
