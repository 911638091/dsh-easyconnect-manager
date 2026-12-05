import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'
import { execFile } from 'node:child_process'

const __dirname = dirname(fileURLToPath(import.meta.url))
const SCRIPT = join(__dirname, 'scripts', 'easyconnect.ps1')
const ROUTE = '/__easyconnect__'

/** Host 半：注册一个同源本地路由，Client 面板通过它执行 EasyConnect 控制脚本。 */
export const inject = ['webServer', 'connection']

function sendJson(res, status, payload) {
  res.statusCode = status
  res.setHeader('content-type', 'application/json; charset=utf-8')
  res.setHeader('cache-control', 'no-store')
  res.end(JSON.stringify(payload))
}

function readJson(req) {
  return new Promise((resolve, reject) => {
    let size = 0
    const chunks = []
    req.on('data', chunk => {
      size += chunk.length
      if (size > 16 * 1024) {
        reject(new Error('请求体过大'))
        req.destroy()
        return
      }
      chunks.push(chunk)
    })
    req.on('end', () => {
      if (!chunks.length) return resolve({})
      try {
        resolve(JSON.parse(Buffer.concat(chunks).toString('utf8')))
      } catch (e) {
        reject(new Error('请求体不是合法 JSON'))
      }
    })
    req.on('error', reject)
  })
}

/** 运行 PowerShell 脚本，返回解析后的 JSON。 */
function runScript(action) {
  return new Promise((resolve, reject) => {
    execFile(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT, '-Action', action],
      { encoding: 'utf8', windowsHide: true, timeout: 120_000, maxBuffer: 1024 * 1024 },
      (error, stdout, stderr) => {
        const lines = String(stdout || '').split(/\r?\n/).map(s => s.trim()).filter(Boolean)
        let payload = null
        for (let i = lines.length - 1; i >= 0; i--) {
          try {
            const parsed = JSON.parse(lines[i])
            if (parsed && typeof parsed === 'object' && 'ok' in parsed) {
              payload = parsed
              break
            }
          } catch (e) { /* 继续往前找 */ }
        }
        if (!payload) {
          const detail = String(stderr || stdout || (error && error.message) || '').trim().slice(0, 300)
          return reject(new Error(`控制脚本没有返回有效结果${detail ? `：${detail}` : ''}`))
        }
        // 脚本返回了结构化结果就交给面板展示（其中 ok:false 会显示为用户可读的原因）
        resolve(payload)
      },
    )
  })
}

export function apply(ctx) {
  ctx.effect(() => ctx.webServer.register({
    kind: 'exact',
    path: ROUTE,
    handler: async (req, res) => {
      // 复用 DSH 的连接信任检查（Host/Origin 防 DNS 重绑定 + 登录 cookie）
      const rejection = ctx.connection.requestRejection(req)
      if (rejection !== undefined) {
        res.statusCode = rejection
        res.end(rejection === 401 ? 'unauthorized' : 'forbidden')
        return
      }
      if (req.method !== 'POST') {
        res.statusCode = 405
        res.end('method not allowed')
        return
      }
      // 只接受 JSON，避免跨站表单提交
      const essence = String(req.headers['content-type']).split(';', 1)[0]?.trim().toLowerCase()
      if (essence !== 'application/json') {
        res.statusCode = 415
        res.end('content-type must be application/json')
        return
      }
      try {
        const body = await readJson(req)
        const action = String(body.action || '')
        if (!['status', 'connect', 'disconnect'].includes(action)) {
          sendJson(res, 200, { ok: false, message: '未知操作' })
          return
        }
        const result = await runScript(action)
        sendJson(res, 200, result)
      } catch (e) {
        sendJson(res, 200, { ok: false, message: e instanceof Error ? e.message : String(e) })
      }
    },
  }), 'easyconnect: http route')
}
