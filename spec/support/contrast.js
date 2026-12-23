// Finds visible text below the WCAG AA contrast ratio (4.5, or 3 for large text).
(() => {
  const canvas = document.createElement("canvas").getContext("2d", { willReadFrequently: true })
  const parsed = new Map()
  const rgba = color => {
    if (!parsed.has(color)) parsed.set(color, parse(color))
    return parsed.get(color)
  }
  const parse = color => {
    canvas.clearRect(0, 0, 1, 1)
    canvas.fillStyle = color
    canvas.fillRect(0, 0, 1, 1)
    const [r, g, b, a] = canvas.getImageData(0, 0, 1, 1).data
    return [r, g, b, a / 255]
  }
  const over = (top, bottom) => top.slice(0, 3).map((value, i) => value * top[3] + bottom[i] * (1 - top[3])).concat(1)
  const background = element => {
    const layers = []
    for (let node = element; node; node = node.parentElement) {
      const color = rgba(getComputedStyle(node).backgroundColor)
      if (color[3] > 0) layers.push(color)
      if (color[3] === 1) break
    }
    return layers.reverse().reduce((below, layer) => over(layer, below), [255, 255, 255, 1])
  }
  const luminance = color => {
    const [r, g, b] = color.map(value => (value /= 255) <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
  }
  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT)
  const seen = new Set(), problems = []
  while (walker.nextNode()) {
    const element = walker.currentNode.parentElement
    if (!walker.currentNode.data.trim() || seen.has(element)) continue
    seen.add(element)
    if (!element.checkVisibility() || element.closest(".sr-only, svg, :disabled, option, .skip-link")) continue
    const style = getComputedStyle(element), below = background(element)
    const [a, b] = [luminance(over(rgba(style.color), below)), luminance(below)].sort((x, y) => y - x)
    const ratio = (a + 0.05) / (b + 0.05), size = parseFloat(style.fontSize)
    const needed = size >= 24 || (size >= 18.66 && style.fontWeight >= 700) ? 3 : 4.5
    if (ratio < needed) problems.push(`${ratio.toFixed(2)} for "${element.textContent.trim().slice(0, 40)}"`)
  }
  return problems
})()
