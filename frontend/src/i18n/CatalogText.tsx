import { useEffect, useState } from 'react'
import { activeLanguage, useLanguage, type Language } from './language'
import messages from './messages.json'

const cache = new Map<string, string>()
const inFlight = new Map<string, Promise<string>>()
const waiting = new Map<string, { text: string; target: Language; resolve: ((value: string) => void)[]; reject: (() => void)[] }>()
let timer: ReturnType<typeof setTimeout> | undefined
const endpoint = (import.meta.env.VITE_CATALOG_TRANSLATION_URL || '/display-translation').replace(/\/$/, '')

function requestTranslation(text: string, target: Language) {
  const key = `${target}:${text}`
  const saved = cache.get(key)
  if (saved !== undefined) return Promise.resolve(saved)
  const active = inFlight.get(key)
  if (active) return active
  const request = new Promise<string>((resolve, reject) => {
    const prior = waiting.get(key)
    if (prior) { prior.resolve.push(resolve); prior.reject.push(() => reject(new Error('Translation unavailable'))) }
    else waiting.set(key, { text, target, resolve: [resolve], reject: [() => reject(new Error('Translation unavailable'))] })
    if (!timer) timer = setTimeout(() => { timer = undefined; void flush() }, 30)
  }).finally(() => { inFlight.delete(key) })
  inFlight.set(key, request)
  return request
}
async function flush() {
  const all = [...waiting.entries()]
  all.forEach(([key]) => waiting.delete(key))
  for (const target of ['zh', 'en'] as const) {
    const entries = all.filter(([, item]) => item.target === target)
    if (!entries.length) continue
    // The service isolates failures per item, so one description cannot hide titles.
    const batch = entries.slice(0, 8)
    try {
      const response = await fetch(`${endpoint}/translate`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ target, texts: batch.map(([, item]) => item.text) }), signal: AbortSignal.timeout(90000) })
      if (!response.ok) throw new Error('Translation unavailable')
      const result = await response.json() as { translations: (string | null)[] }
      if (!Array.isArray(result.translations) || result.translations.length !== batch.length) throw new Error('Invalid translation')
      batch.forEach(([key, item], row) => {
        const value = result.translations[row]
        if (typeof value !== 'string' || !value) { item.reject.forEach(reject => reject()); return }
        cache.set(key, value); item.resolve.forEach(resolve => resolve(value))
      })
      while (cache.size > 2000) cache.delete(cache.keys().next().value!)
    } catch { batch.forEach(([, item]) => item.reject.forEach((reject) => reject())) }
    if (entries.length > batch.length) {
      const remainder = entries.slice(batch.length)
      // Remaining pending requests are processed in subsequent bounded batches.
      remainder.forEach(([key, item]) => waiting.set(key, item))
      if (!timer) timer = setTimeout(() => { timer = undefined; void flush() }, 0)
    }
  }
}

/** Translate display text without replacing stored or user-authored values. */
export function CatalogText({ text }: { text: string }) {
  useLanguage()
  const language = activeLanguage()
  // Translate original free text; the service preserves Chinese and model names.
  const hasChinese = /[\u3400-\u9fff]/u.test(text)
  const fixed = language === 'en' ? (messages as Record<string, string>)[text] ?? text : text
  const prose = text.replace(/\b(?:Apple|MacBook(?:\s+(?:Air|Pro))?|iPhone|iPad|iMac|AirPods|ThinkPad|Lenovo|Huawei|Xiaomi|Redmi|Samsung|Sony|Canon|Nikon|Fujifilm|DJI|Nintendo|Switch|ASUS|ROG|Dell|HP|Acer|OPPO|vivo|realme|OnePlus|HONOR|Microsoft|Surface|Logitech|JBL|Bose|Beats|Kindle|Casio|Nike|adidas|Uniqlo|Decathlon|IKEA|MUJI|SSD|HDD|RAM|ROM|USB(?:-C)?|CPU|GPU|DDR\d|OLED|LCD|LED|HDR|HDMI|RTX|GTX|NVMe|Wi-Fi|Cosplay|PVC)\b|\b(?=[A-Za-z0-9.+-]*[A-Za-z])(?=[A-Za-z0-9.+-]*\d)[A-Za-z0-9]+(?:[.+-][A-Za-z0-9]+)*(?:\s+(?:Pro|Plus|Max|Ultra|Air))?\b/gi, '')
  const needsTranslation = fixed === text && (language === 'en' ? hasChinese : /[a-zA-Z]{3}/.test(prose))
  const key = `${language}:${text}`
  const [result, setResult] = useState({ key: '', text: '', failed: false })
  useEffect(() => {
    if (!needsTranslation) return
    let current = true
    void requestTranslation(text, language).then((value) => { if (current) setResult({ key, text: value, failed: false }) }).catch(() => { if (current) setResult({ key, text, failed: true }) })
    return () => { current = false }
  }, [key, language, needsTranslation, text])
  if (!needsTranslation) return <span data-original-text>{fixed}</span>
  const value = cache.get(key) ?? (result.key === key ? result.text : '')
  const failed = result.key === key && result.failed
  return <span data-original-text aria-busy={!value} title={failed ? language === 'en' ? 'Translation unavailable; original text shown.' : '翻译暂不可用，当前显示原文。' : undefined}>
    {value || <span className="catalog-placeholder" aria-label={language === 'en' ? 'Loading content' : '正在加载内容'} />}
  </span>
}
