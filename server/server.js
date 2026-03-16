const fs = require('fs/promises')
const { createReadStream, createWriteStream } = require('fs')
const { createServer } = require('http')
const path = require('path')
const { randomUUID } = require('crypto')

const Busboy = require('busboy')

const {
  TEMP_DIR,
  createMedia,
  deleteMedia,
  ensureStorage,
  getMediaById,
  listMedia,
  replaceSubtitle,
  resolveStoredFile,
  safeUnlink
} = require('./mediaStore')
const {
  applyControl,
  connectPartyStream,
  createParty,
  getPartyState,
  hasActivePartyForMedia,
  joinParty,
  leaveParty
} = require('./partyStore')

let server
const STREAM_REQUEST_TIMEOUT_MS = 1000 * 60 * 60 * 4
const KEEP_ALIVE_TIMEOUT_MS = 1000 * 65
const HEADERS_TIMEOUT_MS = 1000 * 66

function setCorsHeaders(response) {
  response.setHeader('Access-Control-Allow-Origin', '*')
  response.setHeader('Access-Control-Allow-Headers', 'Content-Type')
  response.setHeader('Access-Control-Allow-Methods', 'GET,POST,DELETE,OPTIONS')
}

function sendJson(response, statusCode, payload) {
  response.statusCode = statusCode
  setCorsHeaders(response)
  response.setHeader('Content-Type', 'application/json; charset=utf-8')
  response.end(JSON.stringify(payload))
}

function sendNoContent(response) {
  response.statusCode = 204
  setCorsHeaders(response)
  response.end()
}

function sendError(response, statusCode, error) {
  sendJson(response, statusCode, {
    error: error instanceof Error
      ? error.message
      : error
  })
}

function escapeFileName(fileName) {
  return String(fileName || 'download')
    .replace(/"/g, '')
    .replace(/\r/g, '')
    .replace(/\n/g, '')
}

function parseJsonBody(request) {
  return new Promise((resolve, reject) => {
    let data = ''
    request.on('data', chunk => {
      data += chunk
      if (data.length > 1024 * 1024) {
        reject(new Error('Request body is too large.'))
        request.destroy()
      }
    })
    request.on('end', () => {
      if (data.length === 0) {
        resolve({})
        return
      }
      try {
        resolve(JSON.parse(data))
      }
      catch (error) {
        reject(new Error('Body must be valid JSON.'))
      }
    })
    request.on('error', reject)
  })
}

function parseMultipartForm(request) {
  return new Promise((resolve, reject) => {
    const fields = {}
    const fileTasks = {}
    const temporaryFiles = []
    let settled = false

    async function cleanup() {
      await Promise.all(temporaryFiles.map(filePath => safeUnlink(filePath)))
    }

    async function fail(error) {
      if (settled) {
        return
      }
      settled = true
      await cleanup()
      reject(error)
    }

    ensureStorage()
      .then(() => {
        const busboy = Busboy({
          headers: request.headers,
          limits: {
            fields: 10,
            files: 2,
            fileSize: 1024 * 1024 * 1024 * 3
          }
        })

        busboy.on('field', (fieldName, value) => {
          fields[fieldName] = value
        })

        busboy.on('file', (fieldName, file, info) => {
          if (!info.filename) {
            file.resume()
            return
          }

          file.on('limit', () => {
            void fail(new Error('Uploaded file is too large.'))
          })

          if (fieldName === 'video') {
            const tempPath = path.join(TEMP_DIR, `${randomUUID()}${path.extname(info.filename || '').toLowerCase()}`)
            temporaryFiles.push(tempPath)
            let size = 0
            const writer = createWriteStream(tempPath)

            file.on('data', chunk => {
              size += chunk.length
            })
            file.on('error', error => {
              void fail(error)
            })
            writer.on('error', error => {
              void fail(error)
            })

            fileTasks.video = new Promise((resolveVideo, rejectVideo) => {
              writer.on('finish', () => {
                resolveVideo({
                  tempPath,
                  originalName: info.filename,
                  contentType: info.mimeType || 'application/octet-stream',
                  size
                })
              })
              writer.on('error', rejectVideo)
            })

            file.pipe(writer)
            return
          }

          if (fieldName === 'subtitle') {
            const chunks = []
            let size = 0

            file.on('data', chunk => {
              chunks.push(chunk)
              size += chunk.length
            })
            file.on('error', error => {
              void fail(error)
            })

            fileTasks.subtitle = new Promise((resolveSubtitle, rejectSubtitle) => {
              file.on('end', () => {
                resolveSubtitle({
                  content: Buffer.concat(chunks),
                  originalName: info.filename,
                  contentType: info.mimeType || 'text/plain',
                  size
                })
              })
              file.on('error', rejectSubtitle)
            })
            return
          }

          file.resume()
        })

        busboy.on('error', error => {
          void fail(error)
        })

        busboy.on('finish', async () => {
          if (settled) {
            return
          }

          try {
            const files = {}
            const names = Object.keys(fileTasks)
            for (const name of names) {
              files[name] = await fileTasks[name]
            }
            settled = true
            resolve({
              fields,
              files
            })
          }
          catch (error) {
            await cleanup()
            reject(error)
          }
        })

        request.pipe(busboy)
      })
      .catch(reject)
  })
}

function parseByteRange(rangeHeader, size) {
  const match = /^bytes=(\d*)-(\d*)$/.exec(rangeHeader || '')
  if (!match) {
    return null
  }

  const start = match[1] ? Number(match[1]) : 0
  const end = match[2] ? Number(match[2]) : size - 1
  if (!Number.isInteger(start) || !Number.isInteger(end) || start < 0 || end < start || end >= size) {
    return null
  }

  return {
    start,
    end
  }
}

function pipeStreamToResponse(request, response, stream) {
  return new Promise((resolve, reject) => {
    let settled = false

    function cleanup() {
      request.off('aborted', handleAbort)
      response.off('close', handleClose)
      response.off('finish', handleFinish)
      response.off('error', handleError)
      stream.off('error', handleError)
    }

    function settle(callback) {
      if (settled) {
        return
      }

      settled = true
      cleanup()
      callback()
    }

    function handleAbort() {
      settle(() => {
        if (!stream.destroyed) {
          stream.destroy()
        }
        resolve()
      })
    }

    function handleClose() {
      if (response.writableEnded) {
        settle(resolve)
        return
      }

      handleAbort()
    }

    function handleFinish() {
      settle(resolve)
    }

    function handleError(error) {
      settle(() => {
        if (!stream.destroyed) {
          stream.destroy(error)
        }

        if (!response.headersSent && !response.writableEnded && !response.destroyed) {
          reject(error)
          return
        }

        if (!response.destroyed) {
          response.destroy(error)
        }
        resolve()
      })
    }

    request.on('aborted', handleAbort)
    response.on('close', handleClose)
    response.on('finish', handleFinish)
    response.on('error', handleError)
    stream.on('error', handleError)
    stream.pipe(response)
  })
}

async function serveFile(request, response, storedFile, ranged = false) {
  try {
    const stats = await fs.stat(storedFile.absolutePath)
    setCorsHeaders(response)
    response.setHeader('Content-Type', storedFile.contentType)
    response.setHeader('Content-Disposition', `inline; filename="${escapeFileName(storedFile.fileName)}"`)

    if (ranged) {
      response.setHeader('Accept-Ranges', 'bytes')
      const parsedRange = parseByteRange(request.headers.range, stats.size)
      if (request.headers.range && !parsedRange) {
        response.statusCode = 416
        response.setHeader('Content-Range', `bytes */${stats.size}`)
        response.end()
        return
      }
      if (parsedRange) {
        response.statusCode = 206
        response.setHeader('Content-Length', parsedRange.end - parsedRange.start + 1)
        response.setHeader('Content-Range', `bytes ${parsedRange.start}-${parsedRange.end}/${stats.size}`)
        await pipeStreamToResponse(
          request,
          response,
          createReadStream(storedFile.absolutePath, parsedRange)
        )
        return
      }
    }

    response.statusCode = 200
    response.setHeader('Content-Length', stats.size)
    await pipeStreamToResponse(
      request,
      response,
      createReadStream(storedFile.absolutePath)
    )
  }
  catch (error) {
    if (error.code === 'ENOENT') {
      sendError(response, 404, 'File not found.')
      return
    }
    sendError(response, 500, error)
  }
}

function readPartyId(requestUrl, matcher) {
  const match = matcher.exec(requestUrl.pathname)
  return match
    ? decodeURIComponent(match[1])
    : null
}

async function routeRequest(request, response) {
  const requestUrl = new URL(request.url, 'http://localhost')
  const mediaMatch = /^\/api\/media\/([^/]+)$/
  const subtitleMatch = /^\/api\/media\/([^/]+)\/subtitle$/
  const videoMatch = /^\/api\/media\/([^/]+)\/video$/
  const partyMatch = /^\/api\/parties\/([^/]+)$/
  const partyEventsMatch = /^\/api\/parties\/([^/]+)\/events$/
  const partyJoinMatch = /^\/api\/parties\/([^/]+)\/join$/
  const partyLeaveMatch = /^\/api\/parties\/([^/]+)\/leave$/
  const partyControlMatch = /^\/api\/parties\/([^/]+)\/control$/

  if (request.method === 'OPTIONS') {
    sendNoContent(response)
    return
  }

  if (request.method === 'GET' && requestUrl.pathname === '/api/health') {
    sendJson(response, 200, {
      ok: true
    })
    return
  }

  if (request.method === 'GET' && requestUrl.pathname === '/api/media') {
    sendJson(response, 200, {
      media: await listMedia()
    })
    return
  }

  if (request.method === 'POST' && requestUrl.pathname === '/api/media') {
    const form = await parseMultipartForm(request)
    try {
      const media = await createMedia({
        title: form.fields.title,
        description: form.fields.description,
        videoUpload: form.files.video,
        subtitleUpload: form.files.subtitle
      })
      sendJson(response, 201, { media })
    }
    catch (error) {
      if (form.files.video && form.files.video.tempPath) {
        await safeUnlink(form.files.video.tempPath)
      }
      sendError(response, 400, error)
    }
    return
  }

  if (request.method === 'POST' && subtitleMatch.test(requestUrl.pathname)) {
    const mediaId = readPartyId(requestUrl, subtitleMatch)
    const form = await parseMultipartForm(request)
    try {
      const media = await replaceSubtitle(mediaId, form.files.subtitle)
      if (!media) {
        if (form.files.video && form.files.video.tempPath) {
          await safeUnlink(form.files.video.tempPath)
        }
        sendError(response, 404, 'Media not found.')
        return
      }
      sendJson(response, 200, { media })
    }
    catch (error) {
      if (form.files.video && form.files.video.tempPath) {
        await safeUnlink(form.files.video.tempPath)
      }
      sendError(response, 400, error)
    }
    return
  }

  if (request.method === 'DELETE' && mediaMatch.test(requestUrl.pathname)) {
    const mediaId = readPartyId(requestUrl, mediaMatch)
    if (hasActivePartyForMedia(mediaId)) {
      sendError(response, 409, 'This media is still attached to an active party.')
      return
    }
    const deleted = await deleteMedia(mediaId)
    if (!deleted) {
      sendError(response, 404, 'Media not found.')
      return
    }
    sendNoContent(response)
    return
  }

  if (request.method === 'GET' && videoMatch.test(requestUrl.pathname)) {
    const mediaId = readPartyId(requestUrl, videoMatch)
    const storedFile = await resolveStoredFile(mediaId, 'video')
    if (!storedFile) {
      sendError(response, 404, 'Media not found.')
      return
    }
    await serveFile(request, response, storedFile, true)
    return
  }

  if (request.method === 'GET' && subtitleMatch.test(requestUrl.pathname)) {
    const mediaId = readPartyId(requestUrl, subtitleMatch)
    const storedFile = await resolveStoredFile(mediaId, 'subtitle')
    if (!storedFile) {
      sendError(response, 404, 'Subtitle not found.')
      return
    }
    await serveFile(request, response, storedFile, false)
    return
  }

  if (request.method === 'POST' && requestUrl.pathname === '/api/parties') {
    const body = await parseJsonBody(request)
    const media = await getMediaById(body.mediaId)
    if (!media) {
      sendError(response, 404, 'Media not found.')
      return
    }
    sendJson(response, 201, {
      party: createParty(media)
    })
    return
  }

  if (request.method === 'GET' && partyMatch.test(requestUrl.pathname)) {
    const partyId = readPartyId(requestUrl, partyMatch)
    const party = getPartyState(partyId)
    if (!party) {
      sendError(response, 404, 'Party not found.')
      return
    }
    sendJson(response, 200, { party })
    return
  }

  if (request.method === 'POST' && partyJoinMatch.test(requestUrl.pathname)) {
    const partyId = readPartyId(requestUrl, partyJoinMatch)
    const body = await parseJsonBody(request)
    const joinedParty = joinParty(partyId, body.displayName)
    if (!joinedParty) {
      sendError(response, 404, 'Party not found.')
      return
    }
    sendJson(response, 200, joinedParty)
    return
  }

  if (request.method === 'POST' && partyLeaveMatch.test(requestUrl.pathname)) {
    const partyId = readPartyId(requestUrl, partyLeaveMatch)
    const body = await parseJsonBody(request)
    if (!body.clientId) {
      sendError(response, 400, 'clientId is required.')
      return
    }
    const party = leaveParty(partyId, body.clientId)
    if (!party) {
      sendError(response, 404, 'Party or participant not found.')
      return
    }
    sendJson(response, 200, { party })
    return
  }

  if (request.method === 'GET' && partyEventsMatch.test(requestUrl.pathname)) {
    const partyId = readPartyId(requestUrl, partyEventsMatch)
    const clientId = String(requestUrl.searchParams.get('clientId') || '')
    if (!clientId) {
      sendError(response, 400, 'clientId is required.')
      return
    }
    const party = connectPartyStream(partyId, clientId, response)
    if (!party) {
      sendError(response, 404, 'Party or participant not found.')
      return
    }
    response.statusCode = 200
    setCorsHeaders(response)
    response.setHeader('Cache-Control', 'no-cache, no-transform')
    response.setHeader('Connection', 'keep-alive')
    response.setHeader('Content-Type', 'text/event-stream')
    response.setHeader('X-Accel-Buffering', 'no')
    if (typeof response.socket?.setKeepAlive === 'function') {
      response.socket.setKeepAlive(true)
    }
    if (typeof response.flushHeaders === 'function') {
      response.flushHeaders()
    }
    response.write(`data: ${JSON.stringify(party)}\n\n`)
    return
  }

  if (request.method === 'POST' && partyControlMatch.test(requestUrl.pathname)) {
    const partyId = readPartyId(requestUrl, partyControlMatch)
    const body = await parseJsonBody(request)
    try {
      const party = applyControl(
        partyId,
        body.clientId,
        body.action,
        Number(body.currentTime),
        typeof body.paused === 'boolean'
          ? body.paused
          : undefined
      )
      if (!party) {
        sendError(response, 404, 'Party or participant not found.')
        return
      }
      sendJson(response, 200, { party })
    }
    catch (error) {
      sendError(response, 400, error)
    }
    return
  }

  sendError(response, 404, 'Route not found.')
}

function startServer(port) {
  return new Promise((resolve, reject) => {
    ensureStorage()
      .then(() => {
        try {
          server = createServer((request, response) => {
            routeRequest(request, response)
              .catch(error => {
                sendError(response, 500, error)
              })
          })
          server.requestTimeout = STREAM_REQUEST_TIMEOUT_MS
          server.keepAliveTimeout = KEEP_ALIVE_TIMEOUT_MS
          server.headersTimeout = HEADERS_TIMEOUT_MS
          server.listen(port, () => {
            resolve(server.address().port)
          })
        }
        catch (error) {
          reject(error)
        }
      })
      .catch(reject)
  })
}

function stopServer() {
  if (server) {
    server.close()
  }
}

module.exports = {
  startServer,
  stopServer
}