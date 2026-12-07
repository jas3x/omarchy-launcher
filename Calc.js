.pragma library

// A small recursive-descent evaluator: arithmetic, ^, !, %, constants and
// the usual functions. Returns null for anything that is not a complete,
// finite expression so the launcher never shows a half-parsed result.

var CONSTANTS = { pi: Math.PI, e: Math.E, tau: Math.PI * 2 }

var FUNCTIONS = {
  sin: Math.sin, cos: Math.cos, tan: Math.tan,
  asin: Math.asin, acos: Math.acos, atan: Math.atan,
  sqrt: Math.sqrt, cbrt: Math.cbrt, abs: Math.abs,
  ln: Math.log, log: Math.log10, log10: Math.log10, exp: Math.exp,
  floor: Math.floor, ceil: Math.ceil, round: Math.round,
  min: Math.min, max: Math.max, pow: Math.pow
}

var UNITS = {
  // length, metres
  mm: ["length", 0.001], cm: ["length", 0.01], m: ["length", 1],
  km: ["length", 1000], in: ["length", 0.0254], ft: ["length", 0.3048],
  yd: ["length", 0.9144], mi: ["length", 1609.344], nmi: ["length", 1852],
  // mass, kilograms
  mg: ["mass", 0.000001], g: ["mass", 0.001], kg: ["mass", 1],
  oz: ["mass", 0.028349523125], lb: ["mass", 0.45359237], st: ["mass", 6.35029318],
  // speed, metres per second
  "m/s": ["speed", 1], "km/h": ["speed", 0.2777777778], mph: ["speed", 0.44704],
  kn: ["speed", 0.5144444444],
  // volume, litres
  ml: ["volume", 0.001], l: ["volume", 1], cup: ["volume", 0.2365882365],
  pt: ["volume", 0.473176473], qt: ["volume", 0.946352946], gal: ["volume", 3.785411784],
  floz: ["volume", 0.0295735295625],
  // data, bytes
  b: ["data", 1], kb: ["data", 1000], kib: ["data", 1024], mb: ["data", 1000000],
  mib: ["data", 1048576], gb: ["data", 1000000000], gib: ["data", 1073741824],
  tb: ["data", 1000000000000], tib: ["data", 1099511627776],
  // time, seconds
  s: ["time", 1], min: ["time", 60], h: ["time", 3600], d: ["time", 86400],
  wk: ["time", 604800],
  // temperature uses its own conversion
  c: ["temperature", 1], f: ["temperature", 1], k: ["temperature", 1]
}

var UNIT_NAMES = {
  "m/s": "m/s", "km/h": "km/h", mph: "mph", kn: "kn",
  c: "°C", f: "°F", k: "K"
}

function unitLabel(unit) {
  return UNIT_NAMES[unit] || unit
}

function formatNumber(value) {
  if (typeof value !== "number" || !isFinite(value)) return ""
  var abs = Math.abs(value)
  var text
  if (abs !== 0 && (abs >= 1e13 || abs < 1e-7)) {
    text = value.toExponential(8).replace(/\.?0+e/, "e")
  } else {
    text = String(Math.round(value * 1e10) / 1e10)
    if (text.indexOf("e") === -1 && text.indexOf(".") !== -1)
      text = text.replace(/0+$/, "").replace(/\.$/, "")
  }
  var parts = text.split(".")
  parts[0] = parts[0].replace(/\B(?=(\d{3})+(?!\d))/g, ",")
  return parts.join(".")
}

function convert(source) {
  var match = String(source).trim().match(/^(-?\d+(?:\.\d+)?)\s*([a-zA-Z/°]+)\s*(?:to|in|->|→)\s*([a-zA-Z/°]+)$/i)
  if (!match) return null
  var amount = parseFloat(match[1])
  var from = match[2].toLowerCase().replace("°", "")
  var to = match[3].toLowerCase().replace("°", "")
  var a = UNITS[from]
  var b = UNITS[to]
  if (!a || !b || a[0] !== b[0]) return null

  var result
  if (a[0] === "temperature") {
    var celsius = from === "c" ? amount : (from === "f" ? (amount - 32) * 5 / 9 : amount - 273.15)
    result = to === "c" ? celsius : (to === "f" ? celsius * 9 / 5 + 32 : celsius + 273.15)
  } else {
    result = amount * a[1] / b[1]
  }
  if (!isFinite(result)) return null
  return {
    value: result,
    text: formatNumber(result) + " " + unitLabel(to),
    detail: formatNumber(amount) + " " + unitLabel(from)
  }
}

function evaluate(source) {
  var text = String(source == null ? "" : source).trim()
  if (!text || text.length > 200) return null
  if (!/^[0-9a-zA-Z_+\-*/^%().!\s]+$/.test(text)) return null

  var pos = 0

  function skipSpace() {
    while (pos < text.length && /\s/.test(text[pos])) pos++
  }

  function peek() {
    skipSpace()
    return text[pos]
  }

  function parseNumber() {
    skipSpace()
    var start = pos
    while (pos < text.length && /[0-9]/.test(text[pos])) pos++
    if (text[pos] === ".") {
      pos++
      while (pos < text.length && /[0-9]/.test(text[pos])) pos++
    }
    if (pos === start) return null
    return parseFloat(text.slice(start, pos))
  }

  function parseIdent() {
    skipSpace()
    var start = pos
    if (pos >= text.length || !/[a-zA-Z_]/.test(text[pos])) return ""
    pos++
    while (pos < text.length && /[a-zA-Z0-9_]/.test(text[pos])) pos++
    return text.slice(start, pos)
  }

  function parseExpression() { return parseAdditive() }

  function parseAdditive() {
    var value = parseMultiplicative()
    if (value === null) return null
    while (true) {
      var c = peek()
      if (c === "+") { pos++; var r = parseMultiplicative(); if (r === null) return null; value += r }
      else if (c === "-") { pos++; var s = parseMultiplicative(); if (s === null) return null; value -= s }
      else return value
    }
  }

  function parseMultiplicative() {
    var value = parseUnary()
    if (value === null) return null
    while (true) {
      var c = peek()
      if (c === "*") { pos++; var r = parseUnary(); if (r === null) return null; value *= r }
      else if (c === "/") { pos++; var s = parseUnary(); if (s === null) return null; value /= s }
      else return value
    }
  }

  function parseUnary() {
    var c = peek()
    if (c === "-") { pos++; var v = parseUnary(); return v === null ? null : -v }
    if (c === "+") { pos++; return parseUnary() }
    return parsePower()
  }

  function parsePower() {
    var base = parsePostfix()
    if (base === null) return null
    if (peek() === "^") {
      pos++
      var exponent = parseUnary()
      if (exponent === null) return null
      return Math.pow(base, exponent)
    }
    return base
  }

  function parsePostfix() {
    var value = parsePrimary()
    if (value === null) return null
    while (true) {
      var c = peek()
      if (c === "!") {
        pos++
        if (value < 0 || value > 170 || Math.floor(value) !== value) return null
        var factorial = 1
        for (var i = 2; i <= value; i++) factorial *= i
        value = factorial
      } else if (c === "%") {
        pos++
        value = value / 100
      } else {
        return value
      }
    }
  }

  function parsePrimary() {
    skipSpace()
    if (text[pos] === "(") {
      pos++
      var inner = parseExpression()
      if (inner === null || peek() !== ")") return null
      pos++
      return inner
    }
    var number = parseNumber()
    if (number !== null) return number
    var name = parseIdent()
    if (!name) return null
    var lower = name.toLowerCase()
    if (peek() === "(") {
      pos++
      var args = []
      if (peek() !== ")") {
        while (true) {
          var arg = parseExpression()
          if (arg === null) return null
          args.push(arg)
          if (peek() === ",") { pos++; continue }
          break
        }
      }
      if (peek() !== ")") return null
      pos++
      var fn = FUNCTIONS[lower]
      if (!fn) return null
      return fn.apply(null, args)
    }
    if (CONSTANTS.hasOwnProperty(lower)) return CONSTANTS[lower]
    return null
  }

  var value = parseExpression()
  skipSpace()
  if (value === null || pos !== text.length || !isFinite(value)) return null
  return { value: value, text: formatNumber(value) }
}
