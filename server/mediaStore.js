const fs = require('fs/promises')
const path = require('path')
const { randomUUID } = require('crypto')

const { normalizeSubtitleUpload } = require('./subtitle')

const STORAGE_DIR = path.join(__dirname, 'storage')
const TEMP_DIR = path.join(STORAGE_DIR, 'tmp')
const VIDEO_DIR = path.join(STORAGE_DIR, 'videos')
const SUBTITLE_DIR = path.join(STORAGE_DIR, 'subtitles')
const DB_PATH = path.join(STORAGE_DIR, 'media-library.json')

const EMPTY_LIBRARY = {
  media: []
}

const VIDEO_TYPES = {
  '.m4v': 'video/mp4',
  '.mp4': 'video/mp4',
  '.ogg': 'video/ogg',
  '.ogv': 'video/ogg',
  '.webm': 'video/webm'
}

function sanitizeLabel(label) {
  const sanitized = String(label || '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
  return sanitized || 'media'
}

function safeTitle(title, fallback) {
  const normalized = String(title || '').trim()
  return normalized.length > 0
    ? normalized
    : fallback
}

async function safeUnlink(filePath) {
  try {
    await fs.unlink(filePath)
  }
  catch (error) {
    if (error.code !== 'ENOENT') {
      throw error
    }
  }
}

async function ensureStorage() {
  await Promise.all([
    fs.mkdir(TEMP_DIR, { recursive: true }),
    fs.mkdir(VIDEO_DIR, { recursive: true }),
    fs.mkdir(SUBTITLE_DIR, { recursive: true })
  ])
  try {
    await fs.access(DB_PATH)
  }
  catch (error) {
    if (error.code === 'ENOENT') {
      await fs.writeFile(DB_PATH, JSON.stringify(EMPTY_LIBRARY, null, 2))
      return
    }
    throw error
  }
}

async function readLibrary() {
  await ensureStorage()
  try {
    const fileContent = await fs.readFile(DB_PATH, 'utf8')
    const parsed = JSON.parse(fileContent)
    return Array.isArray(parsed.media)
      ? parsed
      : EMPTY_LIBRARY
  }
  catch (error) {
    if (error.code === 'ENOENT') {
      return EMPTY_LIBRARY
    }
    throw error
  }
}

async function writeLibrary(library) {
  await ensureStorage()
  await fs.writeFile(DB_PATH, JSON.stringify(library, null, 2))
}

function toVideoType(fileName, providedContentType) {
  const extension = path.extname(fileName || '').toLowerCase()
  if (VIDEO_TYPES[extension]) {
    return {
      contentType: providedContentType && providedContentType.startsWith('video/')
        ? providedContentType
        : VIDEO_TYPES[extension],
      extension
    }
  }
  throw new Error('Only MP4, WebM and Ogg video files are supported for browser playback.')
}

function serializeMedia(media) {
  return {
    id: media.id,
    title: media.title,
    description: media.description,
    createdAt: media.createdAt,
    updatedAt: media.updatedAt,
    videoContentType: media.video.contentType,
    videoOriginalName: media.video.originalName,
    videoSize: media.video.size,
    videoUrl: `/api/media/${media.id}/video`,
    subtitleOriginalName: media.subtitle ? media.subtitle.originalName : null,
    subtitleUrl: media.subtitle ? `/api/media/${media.id}/subtitle` : null
  }
}

async function listMedia() {
  const library = await readLibrary()
  return library.media
    .slice()
    .sort((left, right) => right.updatedAt.localeCompare(left.updatedAt))
    .map(serializeMedia)
}

async function getMediaById(mediaId) {
  const library = await readLibrary()
  const media = library.media.find(item => item.id === mediaId)
  return media
    ? serializeMedia(media)
    : null
}

async function getMediaRecordById(mediaId) {
  const library = await readLibrary()
  return library.media.find(item => item.id === mediaId) || null
}

async function persistSubtitleUpload(subtitleUpload, baseName) {
  const normalized = normalizeSubtitleUpload(subtitleUpload)
  const storedName = `${baseName}${normalized.extension}`
  const absolutePath = path.join(SUBTITLE_DIR, storedName)
  await fs.writeFile(absolutePath, normalized.content)
  return {
    storedName,
    originalName: subtitleUpload.originalName,
    contentType: normalized.contentType,
    size: normalized.content.length
  }
}

async function createMedia({ title, description, videoUpload, subtitleUpload }) {
  if (!videoUpload || !videoUpload.tempPath) {
    throw new Error('A video file is required to create a media item.')
  }

  const library = await readLibrary()
  const videoInfo = toVideoType(videoUpload.originalName, videoUpload.contentType)
  const mediaId = randomUUID()
  const mediaTitle = safeTitle(title, path.parse(videoUpload.originalName || 'Untitled media').name)
  const baseName = `${sanitizeLabel(mediaTitle)}-${mediaId}`
  const videoStoredName = `${baseName}${videoInfo.extension}`
  const videoPath = path.join(VIDEO_DIR, videoStoredName)
  let subtitleRecord = null

  await fs.rename(videoUpload.tempPath, videoPath)

  try {
    if (subtitleUpload) {
      subtitleRecord = await persistSubtitleUpload(subtitleUpload, baseName)
    }

    const now = new Date().toISOString()
    const mediaRecord = {
      id: mediaId,
      title: mediaTitle,
      description: String(description || '').trim(),
      createdAt: now,
      updatedAt: now,
      video: {
        storedName: videoStoredName,
        originalName: videoUpload.originalName,
        contentType: videoInfo.contentType,
        size: videoUpload.size
      },
      subtitle: subtitleRecord
    }

    library.media.unshift(mediaRecord)
    await writeLibrary(library)
    return serializeMedia(mediaRecord)
  }
  catch (error) {
    await safeUnlink(videoPath)
    if (subtitleRecord) {
      await safeUnlink(path.join(SUBTITLE_DIR, subtitleRecord.storedName))
    }
    throw error
  }
}

async function replaceSubtitle(mediaId, subtitleUpload) {
  if (!subtitleUpload) {
    throw new Error('A subtitle file is required.')
  }

  const library = await readLibrary()
  const mediaIndex = library.media.findIndex(item => item.id === mediaId)
  if (mediaIndex < 0) {
    return null
  }

  const media = library.media[mediaIndex]
  const baseName = `${sanitizeLabel(media.title)}-${media.id}`
  const previousSubtitle = media.subtitle
  const nextSubtitle = await persistSubtitleUpload(subtitleUpload, baseName)

  media.subtitle = nextSubtitle
  media.updatedAt = new Date().toISOString()
  await writeLibrary(library)

  if (previousSubtitle) {
    await safeUnlink(path.join(SUBTITLE_DIR, previousSubtitle.storedName))
  }

  return serializeMedia(media)
}

async function deleteMedia(mediaId) {
  const library = await readLibrary()
  const mediaIndex = library.media.findIndex(item => item.id === mediaId)
  if (mediaIndex < 0) {
    return false
  }

  const media = library.media[mediaIndex]
  library.media.splice(mediaIndex, 1)
  await writeLibrary(library)

  await safeUnlink(path.join(VIDEO_DIR, media.video.storedName))
  if (media.subtitle) {
    await safeUnlink(path.join(SUBTITLE_DIR, media.subtitle.storedName))
  }
  return true
}

async function resolveStoredFile(mediaId, kind) {
  const media = await getMediaRecordById(mediaId)
  if (!media) {
    return null
  }

  if (kind === 'video') {
    return {
      absolutePath: path.join(VIDEO_DIR, media.video.storedName),
      contentType: media.video.contentType,
      fileName: media.video.originalName
    }
  }

  if (kind === 'subtitle' && media.subtitle) {
    return {
      absolutePath: path.join(SUBTITLE_DIR, media.subtitle.storedName),
      contentType: media.subtitle.contentType,
      fileName: media.subtitle.originalName
    }
  }

  return null
}

module.exports = {
  TEMP_DIR,
  createMedia,
  deleteMedia,
  ensureStorage,
  getMediaById,
  listMedia,
  replaceSubtitle,
  resolveStoredFile,
  safeUnlink
}
