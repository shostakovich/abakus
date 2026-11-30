import { MONTHS, chartHook, cssColor, inkColor, formatEuros, reducedMotion, series, transparent } from "../charts.js"

function niceAxis(peak) {
  if (peak <= 0) return { step: 1, max: 5 }
  const power = 10 ** Math.floor(Math.log10(peak / 5))
  const steps = [0.1, 1, 10].flatMap((p) => [1, 2, 2.5, 5].map((n) => n * p * power))
  const fits = steps
    .map((step) => ({ step, max: Math.ceil(peak / step) * step }))
    .filter(({ step, max }) => max / step >= 3 && max / step <= 5)
  return fits.reduce((best, s) => (s.max < best.max || (s.max === best.max && s.step > best.step) ? s : best))
}

const places = (step) => {
  const [, fraction = ""] = String(Number(step.toPrecision(6))).split(".")
  return fraction.length
}

function euroTicks(step) {
  const scale = step >= 1000 ? 1000 : 1
  const digits = places(step / scale)
  const format = new Intl.NumberFormat("de-DE", { minimumFractionDigits: digits, maximumFractionDigits: digits })
  const unit = scale === 1000 ? "\u00a0T€" : "\u00a0€"
  return (euros) => `${format.format(euros / scale)}${unit}`
}

function barOptions(el, { step, max, stacked = false, tooltip, plugins = {}, padding = { top: 6, bottom: 0 } }) {
  const [muted, grid] = [inkColor(el, 70), inkColor(el, 10)]
  const font = { family: getComputedStyle(el).fontFamily, size: 12 }

  return {
    maintainAspectRatio: false,
    animation: reducedMotion() ? false : { duration: 300 },
    interaction: { mode: "index", intersect: false },
    layout: { padding },
    scales: {
      x: {
        stacked,
        grid: { display: false },
        border: { display: true, color: muted },
        ticks: { color: muted, font, maxRotation: 0, autoSkip: false },
      },
      y: {
        stacked,
        min: 0,
        max,
        grid: { color: grid, drawTicks: false },
        border: { display: false, dash: [3, 4] },
        ticks: { stepSize: step, padding: 6, color: muted, font, callback: euroTicks(step) },
      },
    },
    plugins: {
      legend: { display: false },
      tooltip: {
        ...tooltip,
        callbacks: {
          label: (item) => ` ${item.dataset.label}: ${formatEuros(item.parsed.y)}`,
          ...tooltip.callbacks,
        },
      },
      ...plugins,
    },
  }
}

// This year in series 1, the years before in 2 and 8, as the page names them.
export const DividendChart = chartHook("dividend-chart", ({ years }, el) => {
  const compact = el.clientWidth < 576
  const euros = years.map(({ amounts }) => amounts.map((cents) => cents / 100))
  const { step, max } = niceAxis(Math.max(0, ...euros.flat()))

  return {
    type: "bar",
    data: {
      labels: compact ? MONTHS.map((month) => month[0]) : MONTHS,
      datasets: years.map(({ year, colour }, i) => ({
        label: String(year),
        data: euros[i],
        backgroundColor: series(el, colour).fill,
        borderColor: series(el, colour).line,
        borderWidth: 1,
        borderRadius: { topLeft: 3, topRight: 3 },
        borderSkipped: "start",
        categoryPercentage: compact ? 0.94 : 0.86,
        barPercentage: compact ? 1 : 0.9,
      })),
    },
    options: barOptions(el, {
      step,
      max,
      tooltip: { callbacks: { title: ([item]) => MONTHS[item.dataIndex] } },
    }),
  }
})

// A diagonal hatch in `color` on transparent ground, for the withholding tax.
function hatch(color) {
  const tile = document.createElement("canvas")
  tile.width = tile.height = 6
  const context = tile.getContext("2d")
  context.strokeStyle = color
  context.lineWidth = 1.5
  context.beginPath()
  context.moveTo(0, 6)
  context.lineTo(6, 0)
  context.stroke()
  return context.createPattern(tile, "repeat")
}

// Vertical lines at a day of a month: where the Sparer-Pauschbetrag runs out and today. A label
// stands right of its line unless it would reach the next line or the edge.
const markers = {
  id: "dividendMarkers",
  afterDatasetsDraw(chart, _args, { lines = [], font }) {
    const { ctx, chartArea, scales } = chart
    const width = scales.x.width / scales.x.ticks.length
    const xs = lines.map(({ month, fraction }) => scales.x.getPixelForTick(month) - width / 2 + fraction * width)

    lines.forEach((line, i) => {
      const x = xs[i]
      const later = xs.filter((other, j) => j > i)
      ctx.save()
      ctx.strokeStyle = ctx.fillStyle = line.color
      ctx.lineWidth = 1.5
      ctx.setLineDash(line.dashed ? [4, 3] : [])
      ctx.beginPath()
      ctx.moveTo(x, chartArea.top - 4)
      ctx.lineTo(x, chartArea.bottom)
      ctx.stroke()
      ctx.font = `600 12px ${font}`
      const text = ctx.measureText(line.label).width
      const limit = Math.min(chartArea.right, ...later.map((other) => other - 8))
      const start = x + 4 + text <= limit ? x + 4 : Math.max(chartArea.left, x - 4 - text)
      ctx.fillText(line.label, start, chartArea.top - 8)
      ctx.restore()
    })
  },
}

// One year by month: received, announced and forecast stacked in series 1, the taxes on top.
export const DividendYearChart = chartHook("dividend-year-chart", ({ months, lines, taxes }, el) => {
  const one = series(el, "chart-1")
  const eight = series(el, "chart-8")
  const compact = el.clientWidth < 420
  const euros = (key) => months.map((month) => month[key] / 100)
  const parts = { received: euros("received"), announced: euros("announced"), forecast: euros("forecast"),
    withholding: taxes ? euros("withholding") : months.map(() => 0),
    abgeltung: taxes ? euros("abgeltung") : months.map(() => 0) }
  const sums = months.map((_month, i) => Object.values(parts).reduce((sum, values) => sum + values[i], 0))
  const { step, max } = niceAxis(Math.max(0, ...sums))
  const bar = { borderSkipped: "start", categoryPercentage: compact ? 0.8 : 0.7, barPercentage: 1, borderWidth: 1 }
  const font = getComputedStyle(el).fontFamily

  return {
    type: "bar",
    plugins: [markers],
    data: {
      labels: compact ? MONTHS.map((month) => month[0]) : MONTHS,
      datasets: [
        { ...bar, label: "erhalten", data: parts.received, backgroundColor: one.fill, borderColor: one.line },
        // Matches the keys in depot.css (.app-dividend-key-*).
        { ...bar, label: "angekündigt", data: parts.announced,
          backgroundColor: transparent(el, "var(--color-chart-1-fill)", 0.6), borderColor: one.line },
        { ...bar, label: "Prognose", data: parts.forecast,
          backgroundColor: transparent(el, "var(--color-chart-1-fill)", 0.15), borderColor: one.line },
        { ...bar, label: "Quellensteuer", data: parts.withholding, backgroundColor: hatch(eight.line),
          borderColor: eight.line },
        { ...bar, label: "Abgeltungsteuer", data: parts.abgeltung,
          backgroundColor: transparent(el, "var(--color-chart-8-fill)", 0.55), borderColor: eight.line },
      ],
    },
    options: barOptions(el, {
      step,
      max,
      stacked: true,
      tooltip: {
        // A month without any amount has no items left, and so no title.
        filter: (item) => item.parsed.y > 0,
        callbacks: { title: (items) => (items.length ? months[items[0].dataIndex].title : "") },
      },
      plugins: { dividendMarkers: { font, lines: lines.map((line) => ({ ...line, color: cssColor(el, line.color) })) } },
      padding: { top: 22, bottom: 0 },
    }),
  }
})
