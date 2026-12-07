.pragma library

// Ranking helpers for the launcher. Pure functions only: the launcher owns
// the data, this owns the scoring.

function isBoundary(text, index) {
  if (index <= 0) return true
  return /[\s_\-/.()\[\]]/.test(text.charAt(index - 1))
}

// Higher is better, -1 means the query is not a subsequence of the text.
function fuzzyScore(query, text) {
  var q = String(query || "").toLowerCase()
  var t = String(text || "").toLowerCase()
  if (!q) return 0
  if (!t) return -1

  if (t === q) return 1200
  var direct = t.indexOf(q)
  if (direct === 0) return 1000 - t.length * 0.1
  if (direct > 0) return 800 - direct * 2 - t.length * 0.1

  var qi = 0
  var score = 0
  var streak = 0
  var last = -2
  var skipped = 0
  for (var i = 0; i < t.length && qi < q.length; i++) {
    if (t.charAt(i) !== q.charAt(qi)) continue
    var bonus = 10
    if (i === last + 1) {
      streak++
      bonus += streak * 8
    } else {
      if (last >= 0) skipped += i - last - 1
      streak = 0
    }
    if (isBoundary(t, i)) bonus += 18
    score += bonus
    last = i
    qi++
  }
  if (qi < q.length) return -1
  // Scattered matches are much weaker than compact ones: "manifest" should
  // not surface an app just because its comment happens to contain m-a-n-i-f-e-s-t.
  return Math.max(1, score - skipped * 3 - t.length * 0.1)
}

// Best score across a primary text and any secondary matches.
function bestScore(query, primary, secondary) {
  var best = fuzzyScore(query, primary)
  if (secondary) {
    for (var i = 0; i < secondary.length; i++) {
      var s = fuzzyScore(query, secondary[i])
      if (s > 0) s -= 40
      if (s > best) best = s
    }
  }
  return best
}

// items: array; textOf(item, index) returns [primary, ...secondary].
// minScore drops weak fuzzy matches; ratio keeps only results close to the
// best one, so a query with one strong hit does not drag in five weak ones.
function rank(query, items, textOf, minScore, ratio) {
  var out = []
  for (var i = 0; i < items.length; i++) {
    var texts = textOf(items[i], i)
    var primary = texts && texts.length ? texts[0] : ""
    var secondary = texts && texts.length > 1 ? texts.slice(1) : []
    var score = bestScore(query, primary, secondary)
    if (score < 0 || score < (minScore || 0)) continue
    out.push({ item: items[i], score: score, order: i })
  }
  out.sort(function(a, b) {
    if (b.score !== a.score) return b.score - a.score
    return a.order - b.order
  })
  var best = out.length > 0 ? out[0].score : 0
  var cutoff = best * (ratio === undefined ? 0 : ratio)
  var ranked = []
  for (var j = 0; j < out.length; j++) {
    if (out[j].score < cutoff) break
    ranked.push(out[j].item)
  }
  return ranked
}

function clampSelection(index, count) {
  if (count <= 0) return 0
  if (index < 0) return 0
  if (index >= count) return count - 1
  return index
}

function basename(path) {
  var parts = String(path || "").split("/")
  return parts[parts.length - 1] || path
}

function dirname(path) {
  var text = String(path || "")
  var cut = text.lastIndexOf("/")
  return cut > 0 ? text.slice(0, cut) : text
}

function homeRelative(path, home) {
  var text = String(path || "")
  var prefix = String(home || "")
  if (prefix && text.indexOf(prefix) === 0) return "~" + text.slice(prefix.length)
  return text
}
