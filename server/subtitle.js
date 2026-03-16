const path = require('path')

function normalizeNewlines(text) {
  return text
    .replace(/^\uFEFF/, '')
    .replace(/\r\n/g, '\n')
    .replace(/\r/g, '\n')
}

function ensureVttHeader(text) {
  const normalized = normalizeNewlines(text).trim()
  if (normalized.length === 0) {
    return 'WEBVTT\n'
  }
  return normalized.startsWith('WEBVTT')
    ? `${normalized}\n`
    : `WEBVTT\n\n${normalized}\n`
}

function convertSrtBlock(block) {
  const lines = block
    .split('\n')
    .map(line => line.trimEnd())
    .filter(line => line.length > 0)
  if (lines.length === 0) {
    return ''
  }
  if (/^\d+$/.test(lines[0])) {
    lines.shift()
  }
  if (lines.length === 0) {
    return ''
  }
  lines[0] = lines[0].replace(/(\d{2}:\d{2}:\d{2}),(\d{3})/g, '$1.$2')
  return lines.join('\n')
}

function convertSrtToVtt(text) {
  const normalized = normalizeNewlines(text).trim()
  if (normalized.length === 0) {
    return 'WEBVTT\n'
  }
  const blocks = normalized
    .split(/\n{2,}/)
    .map(convertSrtBlock)
    .filter(Boolean)
  return `WEBVTT\n\n${blocks.join('\n\n')}\n`
}

function normalizeSubtitleUpload(upload) {
  const extension = path.extname(upload.originalName || '').toLowerCase()
  const text = upload.content.toString('utf8')
  if (extension === '.srt') {
    return {
      content: Buffer.from(convertSrtToVtt(text), 'utf8'),
      contentType: 'text/vtt',
      extension: '.vtt'
    }
  }
  if (extension === '.vtt') {
    return {
      content: Buffer.from(ensureVttHeader(text), 'utf8'),
      contentType: 'text/vtt',
      extension: '.vtt'
    }
  }
  throw new Error('Only .vtt and .srt subtitle files are supported.')
}

module.exports = {
  convertSrtToVtt,
  normalizeSubtitleUpload
}
