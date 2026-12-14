import { Controller } from "@hotwired/stimulus"

const SVG_NS = "http://www.w3.org/2000/svg"
const STORAGE_KEY = "ibk-dashboard-street-game"
// Mistakes allowed over a whole game, and hints available in it.
const LIVES = 3
const HINTS = 3
// Getting through every street of a game earns this many points for each
// life left.
const LIFE_BONUS = 1
// How far from a street a click still counts, in screen pixels.
const TOLERANCE = { mouse: 12, touch: 24, pen: 16 }
const MIN_VIEW_WIDTH = 250
// Two same-named streets whose ends are this close (in metres) are one street.
const MEETING_DISTANCE = 40
// "Lange Straßen" only asks for streets at least this long, in metres.
const LONG_STREET = 500
// The city in four parts of roughly 120 to 170 streets each.
const CITY_PARTS = [
  { key: "innsbruck-nord", label: "Innsbruck Nord", quarters: ["Hötting", "Hungerburg", "Mariahilf", "Sankt Nikolaus", "Saggen", "Mühlau", "Olympisches Dorf"] },
  { key: "innsbruck-ost", label: "Innsbruck Ost", quarters: ["Pradl", "Reichenau", "Amras", "Gewerbegebiet Roßau"] },
  { key: "innsbruck-sued", label: "Innsbruck Süd", quarters: ["Innenstadt", "Dreiheiligen", "Wilten"] },
  { key: "innsbruck-west", label: "Innsbruck West", quarters: ["Hötting West", "Höttinger Au", "Sieglanger/Mentlberg"] }
]

// "Plätze" only asks for squares: names ending in Platz or Platzl, or with
// that as a word of its own (Bozner Platz, DEZ Vorplatz Ost).
const SQUARE = /platzl?( |$)/i
// "Zentrum": the inner quarters, and of Wilten only what lies inside the
// Südring (Holzhammerstraße, Egger-Lienz-Straße, Anton-Melzer-Straße,
// Graßmayrstraße), those four included.
const CENTRE_QUARTERS = ["Innenstadt", "Wilten", "Saggen", "Sankt Nikolaus", "Dreiheiligen", "Mariahilf"]
const CENTRE_WILTEN = new Set([
  "Adamgasse", "Andreas-Hofer-Straße", "Anton-Melzer-Straße", "Dr.-Karl-von-Grabmayr-Straße", "Edith-Stein-Weg",
  "Egger-Lienz-Straße", "Franz-Fischer-Straße", "Freisingstraße", "Fritz-Pregl-Straße", "Glasmalereistraße",
  "Graßmayrstraße", "Haspingerstraße", "Heiliggeiststraße", "Holzhammerstraße", "Hormayrstraße", "Ilse-Brüll-Gasse",
  "Ing.-Thommen-Straße", "Innerkoflerstraße", "Karmelitergasse", "Leopoldstraße", "Liebeneggstraße", "Lieberstraße",
  "Lois-Welzenbacher-Platz", "Maria-Ducia-Gasse", "Maximilianstraße", "Mentlgasse", "Michael-Gaismair-Straße",
  "Müllerstraße", "Neuhauserstraße", "Notburga-Klammer-Gasse", "Olympiastraße", "Pechestraße", "Peter-Mayr-Straße",
  "Salurner Straße", "Schidlachstraße", "Schöpfstraße", "Sonnenburgplatz", "Sonnenburgstraße", "Speckbacherstraße",
  "Stafflerstraße", "Sterzinger Straße", "Südbahnstraße", "Templstraße", "Tschamlerstraße", "Wiltener Platzl",
  "Zollerstraße"
])
// The menu's first screen: three kinds of game.
const CATEGORIES = [
  { key: "stadt", label: "Die Stadt", note: "Ganz Innsbruck, das Zentrum, nur lange Straßen oder nur Plätze", single: null },
  { key: "viertel", label: "Stadtteile", note: "Innsbruck in vier Teilen oder ein Viertel allein", single: "Ein Viertel allein" },
  { key: "umland", label: "Über die Stadt hinaus", note: "Dörfer und Nachbargemeinden – oder gleich alles", single: "Ein Ort allein" }
]

// ?spiel=Wilten (or alles, innsbruck, umgebung) opens that game directly.
const GAME_PARAM = "spiel"

// "Find the street" game on a map of Innsbruck drawn from OpenStreetMap data
// (public/data/street_game.json, built by script/street_game/build_data.rb).
//
// The map is a single SVG that is panned and zoomed through its viewBox.
// Streets are hit-tested geometrically (nearest street to the click) rather
// than through DOM events: at city scale the lines sit closer together than
// a finger is wide, so "the path under the pointer" would be a lottery.
//
// A game covers one quarter, a quarter of the city (north, east, south,
// west), the whole city, its centre, only its long streets, only its
// squares, the surroundings or everything.
// Streets are cut at quarter borders, so only the stretch of a street inside
// the game's area is in play; the rest is greyed out.
//
// The menu opens on page load. It has three screens: the kind of game (the
// city, its quarters, beyond the city), the games of that kind, each with a
// small map of what it covers, and then the picked game's leaderboard, from
// where a game or practice starts. Behind
// the menu, and whenever "Erkunden" is chosen there, the whole map can be
// explored: hovering or tapping a street shows its name.
//
// A game asks for the area's streets in random order, one click each. Every
// wrong click (or giving up on a street) costs one of three lives; the score
// is the number of streets found before the lives run out, plus a bonus per
// life left for whoever gets through all of them. The best score
// per game and the last game played live in localStorage.
//
// "Üben" is the same without lives, points or an end: a miss only resets the
// streak, the missed street comes back a little later, and the longest
// streak per area is the record. Only games with lives are on the
// leaderboard.
export default class extends Controller {
  static targets = [
    "svg", "prompt", "promptLabel", "feedback", "band", "bar", "score", "lives", "streak", "best", "stats",
    "nameForm", "nameInput", "rank", "boardList", "boardNote",
    "games", "menu", "stepHome", "stepPick", "stepGame", "categories", "resume", "categoryTitle", "categoryNote",
    "detailTitle", "detailNote", "detailMap",
    "tooltip", "selectionLabel", "scoreBox", "livesBox", "bestLabel",
    "hintButton", "skipButton", "nextButton", "restartButton",
    "overlay", "overlayLabel", "overlayScore", "overlayText"
  ]
  static values = { url: String, scoresUrl: String }

  async connect() {
    this.saved = this.load()
    this.kind = this.saved.kind
    this.mode = "explore"
    this.pointers = new Map()
    this.timers = []

    let data
    try {
      const response = await fetch(this.urlValue)
      if (!response.ok) throw new Error(response.status)
      data = await response.json()
    } catch {
      this.ask("", "Die Karte konnte nicht geladen werden.")
      return
    }
    // Stimulus may have disconnected us while the data was loading.
    if (!this.element.isConnected) return

    this.build(data)
    this.bindMap()
    // A ?spiel= link starts that game right away; otherwise the menu opens
    // over the explorable map.
    if (this.requestedGame) this.mode = "quiz"
    this.startGame()
    if (!this.requestedGame) this.openMenu()
  }

  disconnect() {
    this.clearTimers()
    this.resizeObserver?.disconnect()
  }

  // ---- Persistence -------------------------------------------------------

  load() {
    const fallback = { game: "innsbruck", kind: "spiel", name: "", scores: {}, streaks: {} }
    try {
      const stored = JSON.parse(localStorage.getItem(STORAGE_KEY)) ?? {}
      return {
        game: stored.game ?? fallback.game,
        kind: stored.kind === "ueben" ? "ueben" : "spiel",
        name: stored.name ?? "",
        scores: stored.scores ?? {},
        streaks: stored.streaks ?? {}
      }
    } catch {
      return fallback
    }
  }

  save() {
    if (this.game) this.saved.game = this.game.key
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(this.saved))
    } catch {
      // Private mode or a full quota: the game works without remembering.
    }
  }

  // The record: streets found in a game, or the longest streak when practising.
  bestFor(game, kind = this.kind) {
    return (kind === "ueben" ? this.saved.streaks : this.saved.scores)[game.key] ?? 0
  }

  get practice() {
    return this.mode === "quiz" && this.kind === "ueben"
  }

  // ---- Building the map --------------------------------------------------

  build(data) {
    this.mapWidth = data.width
    this.mapHeight = data.height
    this.zones = data.zones
    this.water = data.water
    const svg = this.svgTarget
    const layer = () => svg.appendChild(document.createElementNS(SVG_NS, "g"))
    const zoneLayer = layer()
    const waterLayer = layer()
    const outlineLayer = layer()
    const linkLayer = layer()
    this.streetLayer = layer()
    this.labelLayer = layer()

    this.zones.forEach((zone, index) => {
      zone.element = this.path(zoneLayer, zone.rings.map((ring) => `${this.pathData(ring)}Z`).join(""), "sg-zone")
      zone.hue = (index * 47) % 360
      zone.d = zone.element.getAttribute("d")
      zone.bounds = this.boundsOf(zone.rings)
      zone.element.style.setProperty("--sg-hue", zone.hue)
      zone.labelElement = this.labelLayer.appendChild(document.createElementNS(SVG_NS, "text"))
      zone.labelElement.setAttribute("x", zone.label[0])
      zone.labelElement.setAttribute("y", zone.label[1])
      zone.labelElement.setAttribute("class", "sg-label")
      zone.labelElement.textContent = zone.name
    })

    data.water.forEach((river) => {
      // Rivers are drawn at their rough real width so they scale with the map.
      this.path(waterLayer, this.pathData(river.line), "sg-water").setAttribute("stroke-width", river.name === "Inn" ? 70 : 18)
    })
    this.path(outlineLayer, `${this.pathData(data.city)}Z`, "sg-city")
    // Unnamed roundabouts and links, so that streets do not end in mid-air.
    this.path(linkLayer, (data.links || []).map((line) => this.pathData(line)).join(""), "sg-link")

    // A street is a group of parts, one per quarter it runs through, so a
    // quarter can be played with only the stretch that lies inside it. State
    // (found, wrong, revealed …) is a class on the group; whether a part is
    // in play is a class on the part.
    this.streets = data.streets.map((raw) => {
      const street = { name: raw.n, major: raw.m === 1, active: true, done: false }
      street.element = this.streetLayer.appendChild(document.createElementNS(SVG_NS, "g"))
      street.parts = raw.p.map(([zone, lines]) => ({
        zone,
        lines,
        active: true,
        bounds: this.boundsOf(lines),
        element: this.path(street.element, lines.map((line) => this.pathData(line)).join(""), "sg-street")
      }))
      street.zones = street.parts.map((part) => part.zone)
      street.bounds = this.union(street.parts.map((part) => part.bounds))
      return street
    })
    this.linkContinuations()

    this.games = this.buildGames()
    const requested = new URLSearchParams(window.location.search).get(GAME_PARAM)?.trim().toLowerCase()
    this.requestedGame = this.games.find((game) => requested && [game.key, game.label.toLowerCase()].includes(requested))
    this.game =
      this.requestedGame ??
      this.games.find((game) => game.key === this.saved.game) ??
          this.games.find((game) => game.key === "innsbruck")
      }

  // A street that carries on into a neighbouring municipality is cut there
  // into two streets of the same name. They are found here (same name, ends
  // meeting) so that pointing at one lights up the whole street.
  linkContinuations() {
    const ends = (street) => street.parts.flatMap((part) => part.lines.flatMap((line) => [[line[0], line[1]], [line.at(-2), line.at(-1)]]))
    const byName = new Map()
    for (const street of this.streets) {
      street.whole = [street]
      if (!byName.has(street.name)) byName.set(street.name, [])
      byName.get(street.name).push(street)
    }
    for (const group of byName.values()) {
      if (group.length < 2) continue
      const points = group.map(ends)
      for (let i = 0; i < group.length; i++) {
        for (let j = i + 1; j < group.length; j++) {
          const meet = points[i].some(([ax, ay]) => points[j].some(([bx, by]) => Math.hypot(ax - bx, ay - by) <= MEETING_DISTANCE))
          if (!meet || group[i].whole === group[j].whole) continue
          const whole = [...group[i].whole, ...group[j].whole]
          for (const street of whole) street.whole = whole
        }
      }
    }
    // A street's length is that of the whole street, across every border.
    const lengthOf = (line) => {
      let length = 0
      for (let i = 2; i < line.length; i += 2) length += Math.hypot(line[i] - line[i - 2], line[i + 1] - line[i - 1])
      return length
    }
    for (const street of this.streets) {
      street.length = street.whole.reduce((sum, piece) => sum + piece.parts.reduce((all, part) => all + part.lines.reduce((total, line) => total + lengthOf(line), 0), 0), 0)
    }
  }

  path(parent, d, className) {
    const element = document.createElementNS(SVG_NS, "path")
    element.setAttribute("d", d)
    element.setAttribute("class", className)
    return parent.appendChild(element)
  }

  // Lines arrive as flat [x0, y0, x1, y1, …] arrays.
  pathData(line) {
    let d = `M${line[0]} ${line[1]}`
    for (let i = 2; i < line.length; i += 2) d += `L${line[i]} ${line[i + 1]}`
    return d
  }

  boundsOf(lines) {
    const bounds = { minX: Infinity, minY: Infinity, maxX: -Infinity, maxY: -Infinity }
    for (const line of lines) {
      for (let i = 0; i < line.length; i += 2) {
        bounds.minX = Math.min(bounds.minX, line[i])
        bounds.maxX = Math.max(bounds.maxX, line[i])
        bounds.minY = Math.min(bounds.minY, line[i + 1])
        bounds.maxY = Math.max(bounds.maxY, line[i + 1])
      }
    }
    return bounds
  }

  union(boundsList) {
    return boundsList.reduce((all, b) => ({
      minX: Math.min(all.minX, b.minX), minY: Math.min(all.minY, b.minY),
      maxX: Math.max(all.maxX, b.maxX), maxY: Math.max(all.maxY, b.maxY)
    }), { minX: Infinity, minY: Infinity, maxX: -Infinity, maxY: -Infinity })
  }

  // ---- Games --------------------------------------------------------------

  // The combined games, the city in four parts, plus one game per quarter.
  // A game with a filter only asks for some of its area's streets.
  buildGames() {
    const indexes = (group) => this.zones.flatMap((zone, index) => (!group || zone.group === group ? [index] : []))
    const named = (names) => this.zones.flatMap((zone, index) => (zone.group === "Innsbruck" && names.includes(zone.name) ? [index] : []))
    const wilten = this.zones.findIndex((zone) => zone.name === "Wilten")
    const combined = [
      { key: "innsbruck", category: "stadt", label: "Ganz Innsbruck", note: "Alle Stadtteile", zones: indexes("Innsbruck") },
      {
        key: "innsbruck-zentrum", category: "stadt", label: "Zentrum", detail: true, drawn: true,
        note: "Innenstadt, Mariahilf, St. Nikolaus, Saggen, Dreiheiligen und Wilten bis zum Südring",
        zones: named(CENTRE_QUARTERS), filter: (street, part) => part.zone !== wilten || CENTRE_WILTEN.has(street.name)
      },
      {
        key: "innsbruck-lang", category: "stadt", label: "Lange Straßen", detail: true, drawn: true,
        note: `Nur Straßen ab ${LONG_STREET} m Länge`, zones: indexes("Innsbruck"), filter: (street) => street.length >= LONG_STREET
      },
      {
        key: "plaetze", category: "stadt", label: "Plätze", detail: true, drawn: true, noun: ["Platz", "Plätze"],
        note: "Nur Plätze, in der Stadt und rundherum", zones: indexes(), filter: (street) => SQUARE.test(street.name)
      },
      { key: "alles", category: "umland", label: "Alles", note: "Innsbruck und Umgebung", zones: indexes() },
      { key: "umgebung", category: "umland", label: "Umgebung", note: "Dörfer und Nachbargemeinden", zones: indexes("Umgebung") }
    ]
    const parts = CITY_PARTS.map(({ key, label, quarters }) => {
      const zones = named(quarters)
      return { key, label, category: "viertel", detail: true, note: zones.map((index) => this.zones[index].name).join(", "), zones }
    })
    const single = this.zones
      .map((zone, index) => ({ key: `viertel:${zone.name}`, label: zone.name, single: true, category: zone.group === "Innsbruck" ? "viertel" : "umland", zones: [index] }))
      .sort((a, b) => a.label.localeCompare(b.label, "de"))
    const games = [...combined, ...parts, ...single]
    for (const game of games) {
      // Streets sharing a name are one question.
      game.total = new Set(this.streets.filter((street) => street.parts.some((part) => this.inGame(game, street, part))).map((street) => street.name)).size
    }
    return games
  }

  // Whether a part of a street is asked for in a game: it lies in the game's
  // area and passes the game's filter, if it has one.
  inGame(game, street, part) {
    return game.zones.includes(part.zone) && (!game.filter || game.filter(street, part))
  }

  // "12 Straßen", or "12 Plätze" in the game of squares.
  count(game, number) {
    const [one, many] = game.noun ?? ["Straße", "Straßen"]
    return `${number} ${number === 1 ? one : many}`
  }

  // ---- Menu ----------------------------------------------------------------

  // A small map of what a set of zones covers: those zones in their colours
  // on the greyed-out rest. With a game whose streets are `drawn`, the streets
  // it asks for are drawn in as well, since its zones alone would not tell.
  // `hueOf` overrides a zone's colour.
  miniMap(zoneIndexes, game = null, hueOf = (zone) => zone.hue) {
    const inCity = zoneIndexes.every((index) => this.zones[index].group === "Innsbruck")
    const frame = inCity
      ? this.union(this.zones.filter((zone) => zone.group === "Innsbruck").map((zone) => zone.bounds))
      : { minX: 0, minY: 0, maxX: this.mapWidth, maxY: this.mapHeight }
    const width = frame.maxX - frame.minX
    const svg = document.createElementNS(SVG_NS, "svg")
    svg.setAttribute("viewBox", `${frame.minX} ${frame.minY} ${width} ${frame.maxY - frame.minY}`)
    svg.setAttribute("class", "h-full w-full")
    svg.setAttribute("aria-hidden", "true")

    const chosen = new Set(zoneIndexes)
    const faint = Boolean(game?.drawn)
    this.zones.forEach((zone, index) => {
      const element = this.path(svg, zone.d, "sg-mini-zone")
      if (chosen.has(index)) element.style.fill = `hsl(${hueOf(zone)} ${faint ? "45% 90%" : "65% 72%"})`
    })
    for (const river of this.water) {
      this.path(svg, this.pathData(river.line), "sg-water").setAttribute("stroke-width", river.name === "Inn" ? 70 : 18)
    }
    if (faint) {
      const d = this.streets
        .flatMap((street) => street.parts.filter((part) => this.inGame(game, street, part)))
        .flatMap((part) => part.lines.map((line) => this.pathData(line)))
        .join("")
      this.path(svg, d, "sg-mini-street").setAttribute("stroke-width", width / 260)
    }
    return svg
  }

  make(tag, className, text) {
    const element = document.createElement(tag)
    element.className = className
    if (text !== undefined) element.textContent = text
    return element
  }

  // First screen: the three kinds of game, and a shortcut back into the game
  // played last.
  buildHome() {
    const container = this.categoriesTarget
    container.replaceChildren()
    for (const category of CATEGORIES) {
      const games = this.games.filter((game) => game.category === category.key)
      const button = this.make("button", "group flex cursor-pointer flex-col overflow-hidden rounded-2xl border-2 border-gray-200 text-left transition hover:-translate-y-0.5 hover:border-gray-900 hover:shadow-lg")
      button.type = "button"
      button.dataset.category = category.key
      button.dataset.action = "street-game#chooseCategory"
      const map = this.make("span", "block aspect-[3/2] w-full overflow-hidden bg-gray-50 p-2")
      // The city, the city in its four parts, and what lies around it.
    const group = category.key === "umland" ? "Umgebung" : "Innsbruck"
    const zones = this.zones.flatMap((zone, index) => (zone.group === group ? [index] : []))
    const partOf = (zone) => CITY_PARTS.findIndex((part) => part.quarters.includes(zone.name))
    map.appendChild(category.key === "viertel" ? this.miniMap(zones, null, (zone) => [265, 140, 10, 45][partOf(zone)]) : this.miniMap(zones))
      const text = this.make("span", "flex flex-1 flex-col gap-1 p-4")
      text.append(
        this.make("span", "text-xl font-extrabold tracking-tight", category.label),
        this.make("span", "text-sm text-gray-500", category.note),
        this.make("span", "mt-auto pt-2 text-sm font-bold text-amber-600", `${games.length} Spiele →`)
      )
      button.append(map, text)
      container.appendChild(button)
    }

    const last = this.games.find((game) => game.key === this.saved.game)
    const resume = this.resumeTarget
    resume.classList.toggle("hidden", !last)
    resume.classList.toggle("flex", Boolean(last))
    if (!last) return
    resume.dataset.game = last.key
    const best = this.bestFor(last, "spiel")
    resume.querySelector("[data-role=label]").textContent = last.label
    resume.querySelector("[data-role=note]").textContent = [this.count(last, last.total), best && `Dein Bestwert ${best}`].filter(Boolean).join(" · ")
    resume.querySelector("[data-role=map]").replaceChildren(this.miniMap(last.zones, last))
  }

  // Second screen: the games of one kind. The combined ones as big cards,
  // then every quarter or village.
  buildGameList(category) {
    this.category = category
    this.categoryTitleTarget.textContent = category.label
    this.categoryNoteTarget.textContent = category.note
    const container = this.gamesTarget
    container.replaceChildren()
    const games = this.games.filter((game) => game.category === category.key)

    const cards = this.make("div", "grid grid-cols-2 gap-3")
    for (const game of games.filter((game) => !game.single)) cards.appendChild(this.gameButton(game))
    container.appendChild(cards)

    const single = games.filter((game) => game.single)
    if (!single.length) return
    const grid = this.make("div", "grid grid-cols-2 gap-2 sm:grid-cols-4")
    for (const game of single) grid.appendChild(this.gameButton(game))
    container.append(this.make("h3", "mt-6 mb-2 text-xs font-bold tracking-widest text-gray-500 uppercase", category.single), grid)
  }

  // A tile: a small map of the area, its number of streets, the player's own
  // best and the leaderboard's record.
  gameButton(game) {
    const big = !game.single
    const button = this.make("button", `flex cursor-pointer flex-col overflow-hidden rounded-xl border-2 border-gray-200 text-left transition hover:-translate-y-0.5 hover:border-gray-900 hover:shadow-lg`)
    button.type = "button"
    button.dataset.game = game.key
    button.dataset.action = "street-game#chooseGame"
    const map = this.make("span", `block w-full overflow-hidden bg-gray-50 ${big ? "aspect-[2/1] p-2" : "aspect-[3/2] p-1"}`)
    map.appendChild(this.miniMap(game.zones, game))
    const text = this.make("span", `flex flex-1 flex-col gap-0.5 ${big ? "p-3" : "px-2.5 py-2"}`)
    const label = this.make("span", big ? "text-lg leading-tight font-extrabold" : "text-sm leading-tight font-bold", `${game.label} `)
    const total = this.make("span", "font-normal text-gray-500", `(${game.total})`)
    total.title = this.count(game, game.total)
    label.appendChild(total)
    text.appendChild(label)
    if (game.note) text.appendChild(this.make("span", "text-xs text-gray-500", game.note))
    const stats = this.make("span", "mt-auto flex flex-wrap gap-x-3 pt-1 text-xs tabular-nums text-gray-600")
    for (const role of ["own", "record"]) {
      const line = document.createElement("span")
      line.dataset.role = role
      stats.appendChild(line)
    }
    text.appendChild(stats)
    button.append(map, text)
    return button
  }

  chooseCategory(event) {
    this.showCategory(CATEGORIES.find((category) => category.key === event.currentTarget.dataset.category))
  }

  showCategory(category = this.category ?? CATEGORIES[0]) {
    this.buildGameList(category)
    this.refreshGameList()
    this.loadRecords()
    this.showStep("pick")
  }

  // First step of the menu: an area was picked, show its screen.
  chooseGame(event) {
    this.showDetail(this.games.find((game) => game.key === event.currentTarget.dataset.game))
  }

  // Second step: the area's leaderboard, and the choice between a game with
  // three lives and practice.
  showDetail(game) {
    this.picked = game
    this.detailTitleTarget.textContent = game.label
    this.category = CATEGORIES.find((category) => category.key === game.category)
    this.detailMapTarget.replaceChildren(this.miniMap(game.zones, game))
    const facts = [this.count(game, game.total)]
    if (game.detail) facts.unshift(game.note)
    if (this.bestFor(game, "spiel")) facts.push(`Dein Rekord ${this.bestFor(game, "spiel")}`)
    if (this.bestFor(game, "ueben")) facts.push(`Beste Serie beim Üben ${this.bestFor(game, "ueben")}`)
    this.detailNoteTarget.textContent = facts.join(" · ")
    for (const input of this.nameInputTargets) input.value = this.saved.name
    this.showStep("game")
    this.loadBoard()
  }

  showHome() {
    this.buildHome()
    this.showStep("home")
  }

  // "Zurück" on a game's screen: the games of its kind.
  showPick() {
    this.showCategory()
  }

  showStep(step) {
    this.stepHomeTarget.classList.toggle("hidden", step !== "home")
    this.stepPickTarget.classList.toggle("hidden", step !== "pick")
    this.stepGameTarget.classList.toggle("hidden", step !== "game")
    this.menuTarget.classList.remove("hidden")
    this.menuTarget.classList.add("flex")
  }

  // "Spiel starten" or "Üben" on the area's screen.
  play(event) {
    this.game = this.picked
    this.kind = event.currentTarget.dataset.kind
    this.saved.kind = this.kind
    this.mode = "quiz"
    this.save()
    this.closeMenu()
    this.startGame()
  }

  // Browse the whole map without playing.
  explore() {
    this.mode = "explore"
    this.closeMenu()
    this.startGame()
  }

  openMenu() {
    this.showHome()
  }

  // The leaderboard of the game just played (or being played).
  openBoard() {
    this.showDetail(this.game)
  }

  closeMenu() {
    this.menuTarget.classList.add("hidden")
    this.menuTarget.classList.remove("flex")
  }

  // A click on the dimmed area around the menu closes it.
  backdropClose(event) {
    if (event.target === event.currentTarget) this.closeMenu()
  }

  // Marks the game being played and shows, per game, the player's own best
  // and the leaderboard's record.
  refreshGameList() {
    for (const button of this.gamesTarget.querySelectorAll("button")) {
      const game = this.games.find((candidate) => candidate.key === button.dataset.game)
      const on = this.mode === "quiz" && game === this.game
      button.classList.toggle("border-gray-900", on)
      button.classList.toggle("bg-amber-50", on)
      button.querySelector("[data-role=own]").textContent = `Dein Bestwert ${this.bestFor(game, "spiel") || "–"}`
      button.querySelector("[data-role=record]").textContent = `Rekord ${this.records?.[game.key] ?? "–"}`
    }
    this.selectionLabelTarget.textContent = this.mode === "quiz" ? `${this.game.label}${this.practice ? " · Üben" : ""}` : "Erkunden"
  }

  // Fetches every game's leaderboard record for the tiles.
  async loadRecords() {
    try {
      const response = await fetch(this.scoresUrlValue)
      if (!response.ok) return
      this.records = (await response.json()).records
      this.refreshGameList()
    } catch {
      // The tiles simply keep showing no record.
    }
  }

  resetRecords() {
    if (!window.confirm("Alle Rekorde wirklich zurücksetzen?")) return
    this.saved.scores = {}
    this.saved.streaks = {}
      this.save()
      this.buildHome()
      this.updateStats()
    }

  // ---- Playing -----------------------------------------------------------

  restart() {
    this.startGame()
  }

  startGame({ keepView = false } = {}) {
    this.clearTimers()
    this.hideTooltip()
    this.hideOverlay()
    this.current = null
    this.locked = false
    this.lives = LIVES
    this.hints = this.practice ? Infinity : HINTS
    this.found = new Set()
    this.score = 0
    this.asked = 0
    this.streak = 0
    this.bestStreak = 0
    // Exploring always covers the whole map.
    this.selection = new Set(this.mode === "quiz" ? this.game.zones : this.zones.keys())
    this.statsTarget.classList.toggle("invisible", this.mode !== "quiz")
    this.livesBoxTarget.classList.toggle("hidden", this.practice)
    this.scoreBoxTarget.classList.toggle("hidden", this.practice)
    this.bestLabelTarget.textContent = this.practice ? "Beste Serie" : "Rekord"

    // Streets sharing a name (a Dorfstraße in two villages) are one question;
    // clicking any of them is right.
    this.questions = new Map()
    for (const street of this.streets) {
      street.done = false
      for (const part of street.parts) {
        // Exploring has every street in play; a game may leave some out.
        part.active = this.mode === "quiz" ? this.inGame(this.game, street, part) : true
        part.element.setAttribute("class", ["sg-street", street.major && "sg-major", !part.active && "sg-off"].filter(Boolean).join(" "))
      }
      const activeParts = street.parts.filter((part) => part.active)
      street.active = activeParts.length > 0
      // Zooming to a street means zooming to the stretch that is in play.
      street.bounds = this.union((street.active ? activeParts : street.parts).map((part) => part.bounds))
      street.element.setAttribute("class", this.groupClass(street))
      if (!street.active) continue
      if (!this.questions.has(street.name)) this.questions.set(street.name, [])
      this.questions.get(street.name).push(street)
    }
    // Active streets are painted above the greyed-out ones.
    for (const street of this.streets) if (street.active) this.streetLayer.appendChild(street.element)

    this.zones.forEach((zone, index) => {
      const off = !this.selection.has(index)
      zone.element.setAttribute("class", off ? "sg-zone sg-off" : "sg-zone")
      zone.labelElement.setAttribute("class", off ? "sg-label sg-off" : "sg-label")
    })

    this.total = this.questions.size
    this.queue = this.shuffle([...this.questions.keys()])
    this.refreshGameList()
    this.updateStats()
    if (!keepView || !this.view) this.fitSelection()

    if (this.mode === "explore") {
      this.showButtons()
      this.ask("Erkunden", "Welche Straße?")
      this.say("Tippe eine Straße an, um ihren Namen zu sehen.")
    } else {
      this.nextQuestion()
    }
  }

  groupClass(street, state) {
    return ["sg-group", street.done && "sg-done", state].filter(Boolean).join(" ")
  }

  shuffle(list) {
    for (let i = list.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1))
      ;[list[i], list[j]] = [list[j], list[i]]
    }
    return list
  }

  nextQuestion() {
    this.clearTimers()
    this.clearMarks()
    this.locked = false

    if (this.lives <= 0) return this.finish(false)
    let name = this.queue.shift()
    if (name === undefined) {
      if (!this.practice) return this.finish(true)
      // Practising never ends: once through, everything is asked again.
      for (const street of this.streets) street.done = false
      this.clearMarks()
      this.found.clear()
      this.queue = this.shuffle([...this.questions.keys()])
      name = this.queue.shift()
    }

    this.current = { name, streets: this.questions.get(name), revealed: false }
    this.ask("Wo ist", name)
    this.say("")
    this.hintButtonTarget.textContent = this.practice ? "Tipp" : `Tipp (${this.hints})`
    this.showButtons(this.hints > 0 && "hint", "skip")
  }

  // Removes highlights left over from the previous question.
  clearMarks() {
    for (const street of this.streets) street.element.setAttribute("class", this.groupClass(street))
    for (const zone of this.zones) zone.element.classList.remove("sg-hint")
  }

  showButtons(...names) {
    for (const name of ["hint", "skip", "next", "restart"]) {
      this[`${name}ButtonTarget`].classList.toggle("hidden", !names.includes(name))
    }
  }

  answer(street, point) {
    const question = this.current
    if (!question || this.locked) return

    if (street.name === question.name) return question.revealed ? this.advance() : this.correct()
    if (question.revealed) return

    this.loseLife(`Das war: ${street.name}.`)
    // Stays red, on top of the pulsing right street, until the next question.
    street.whole.forEach((piece) => this.raise(piece, "sg-wrong"))
    this.showTooltip(street.name, point, 1600)
  }

  correct() {
    const question = this.current
    this.locked = true
    this.hideTooltip()
    this.score += 1
    this.asked += 1
    this.streak += 1
    this.bestStreak = Math.max(this.bestStreak, this.streak)
    this.found.add(question.name)
    question.streets.forEach((street) => { street.done = true })
    if (this.practice && this.streak > this.bestFor(this.game)) {
      this.saved.streaks[this.game.key] = this.streak
      this.save()
    }

    this.say(this.streak > 1 ? `Richtig! ${this.streak} in Folge.` : "Richtig!", "good")
    this.pop(this.practice ? this.streakTarget : this.scoreTarget)
    this.clearMarks()
    question.streets.forEach((street) => this.raise(street, "sg-right"))
    this.showButtons()
    this.updateStats()
    this.later(() => this.nextQuestion(), 800)
  }

  // Zooms to a stretch of map that contains the street, off-centre so the
  // middle of the screen does not give it away.
  hint() {
    const question = this.current
    if (!question || question.revealed || this.locked || this.hints <= 0) return
    this.hints -= 1

    const bounds = this.union(question.streets.map((street) => street.bounds))
    const side = Math.max(bounds.maxX - bounds.minX, bounds.maxY - bounds.minY) * 2.5 + 500
    const centerX = (bounds.minX + bounds.maxX) / 2 + (Math.random() - 0.5) * side * 0.5
    const centerY = (bounds.minY + bounds.maxY) / 2 + (Math.random() - 0.5) * side * 0.5
    this.fit({ minX: centerX - side / 2, maxX: centerX + side / 2, minY: centerY - side / 2, maxY: centerY + side / 2 }, 0)

    const zoneIndexes = [...new Set(question.streets.flatMap((street) => street.parts.filter((part) => part.active).map((part) => part.zone)))]
    zoneIndexes.forEach((index) => this.zones[index].element.classList.add("sg-hint"))
    const where = this.game.zones.length > 1 ? ` in ${this.sentenceList(zoneIndexes.map((index) => this.zones[index].name))}` : ""
    this.say(`Sie liegt im gezeigten Ausschnitt${where}.`)
    this.hintButtonTarget.classList.add("hidden")
  }

  sentenceList(names) {
    if (names.length < 2) return names.join("")
    return `${names.slice(0, -1).join(", ")} oder ${names.at(-1)}`
  }

  // Giving up on a street costs a life just like a wrong click.
  skip() {
    if (!this.current || this.current.revealed || this.locked) return
    this.loseLife("")
  }

  // Takes a life and shows where the street would have been. The game only
  // ends on "Weiter", so the last answer can still be looked at.
  loseLife(prefix) {
    const question = this.current
    question.revealed = true
    const lost = this.streak
    this.asked += 1
    this.streak = 0
    question.streets.forEach((street) => this.raise(street, "sg-target"))
    if (this.practice) {
      // The missed street is asked again a few questions later.
      const position = Math.min(this.queue.length, 3 + Math.floor(Math.random() * 5))
      this.queue.splice(position, 0, question.name)
    } else {
      this.lives -= 1
    }

    let left = this.lives === 0 ? "Kein Leben mehr." : `Noch ${this.lives} Leben.`
    if (this.practice) left = lost > 1 ? `Serie von ${lost} beendet.` : ""
    this.say(`${prefix} ${question.name} ist markiert. ${left}`.trim(), "bad")
    this.pop(this.practice ? this.streakTarget : this.livesTarget)
    this.nextButtonTarget.textContent = this.lives === 0 ? "Ergebnis" : "Weiter"
    this.showButtons("next")
    this.updateStats()

    // Show the street with some surroundings so its position sinks in.
    const bounds = this.union(question.streets.map((street) => street.bounds))
    const visible = bounds.minX >= this.view.x && bounds.maxX <= this.view.x + this.view.w &&
      bounds.minY >= this.view.y && bounds.maxY <= this.view.y + this.view.h
    if (!visible) this.fit(bounds, 0.6)
  }

  // "Weiter" after a miss.
  advance() {
    if (!this.current?.revealed || this.locked) return
    this.nextQuestion()
  }

  finish(completed) {
    this.current = null
    this.clearMarks()
    this.hideTooltip()

    // Through every street: each life left is worth extra points.
    const found = this.score
    const bonus = completed ? this.lives * LIFE_BONUS : 0
    this.score += bonus

    const previous = this.bestFor(this.game)
    const record = this.score > previous
    if (record) {
      this.saved.scores[this.game.key] = this.score
      this.save()
      this.refreshGameList()
    }

    const streets = this.count(this.game, found)
    const hearts = `${this.lives} Leben übrig`
    const many = this.count(this.game, this.total)
    const sum = bonus ? `${found} von ${many} + ${bonus} Bonus (${hearts})` : `von ${many}`
    const label = completed ? (this.lives === LIVES ? "Fehlerfrei durchgespielt" : "Alles geschafft") : "Spiel vorbei"
    const text = record ? `Neuer Rekord für ${this.game.label}!` : `Rekord für ${this.game.label}: ${previous}`
    this.ask(label, `${streets} gefunden`)
    this.say(`${bonus ? `+${bonus} Bonus für ${hearts}. ` : ""}${text} Längste Serie: ${this.bestStreak}.`, record ? "good" : "neutral")
    this.showButtons("restart")
    this.updateStats()

    this.overlayLabelTarget.textContent = label
    this.overlayScoreTarget.textContent = this.score
    this.overlayTextTarget.textContent = `${sum} · ${text}`
    this.overlayTarget.classList.remove("hidden")
    this.overlayTarget.classList.add("flex")

    // Leaderboard: enter the result, or ask for a name first.
    this.rankTarget.classList.add("hidden")
    const nameless = this.score > 0 && !this.saved.name
    this.nameFormTarget.classList.toggle("hidden", !nameless)
    this.nameFormTarget.classList.toggle("flex", nameless)
    this.finished = { game: this.game, score: this.score }
    if (this.score > 0 && this.saved.name) this.showRank(this.submitScore(this.game, this.score))
  }

  // ---- Leaderboard ---------------------------------------------------------

  // Sends a result to the leaderboard; resolves to { top, rank, best } or
  // null when there is no name yet or the server cannot be reached.
  async submitScore(game, score) {
    if (!this.saved.name || score <= 0) return null
    try {
      const response = await fetch(this.scoresUrlValue, {
        method: "POST",
        headers: { "Content-Type": "application/json", "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content ?? "" },
        body: JSON.stringify({ game: game.key, name: this.saved.name, score })
      })
      return response.ok ? await response.json() : null
    } catch {
      return null
    }
  }

  async showRank(submission) {
    const result = await submission
    const rank = this.rankTarget
    rank.textContent = result
      ? `Platz ${result.rank} in der Bestenliste als ${this.saved.name}`
      : "Die Bestenliste ist gerade nicht erreichbar."
    rank.classList.remove("hidden")
  }

  // The name form on the result card: remembers the name and enters the result.
  enterName(event) {
    event.preventDefault()
    const input = event.currentTarget.querySelector("input")
    if (!this.setName(input.value) || !this.finished) return
    this.nameFormTarget.classList.add("hidden")
    this.nameFormTarget.classList.remove("flex")
    this.showRank(this.submitScore(this.finished.game, this.finished.score))
  }

  // The name field in the menu.
  rename(event) {
    this.setName(event.currentTarget.value)
  }

  setName(value) {
    this.saved.name = value.trim().replace(/\s+/g, " ").slice(0, 20)
    this.save()
    for (const input of this.nameInputTargets) input.value = this.saved.name
    return this.saved.name !== ""
  }

  // Fills the leaderboard on the picked area's screen.
  async loadBoard() {
    const game = this.picked
    const list = this.boardListTarget
    const note = this.boardNoteTarget
    list.replaceChildren()
    note.textContent = "Lädt …"
    let top
    try {
      const response = await fetch(`${this.scoresUrlValue}?${new URLSearchParams({ game: game.key })}`)
      if (!response.ok) throw new Error(response.status)
      top = (await response.json()).top
    } catch {
      if (game === this.picked) note.textContent = "Die Bestenliste ist gerade nicht erreichbar."
      return
    }
    // Ignore an answer that a newer choice has overtaken.
    if (game !== this.picked) return

    top.forEach((entry, index) => {
      const row = document.createElement("li")
      const mine = entry.name === this.saved.name
      row.className = `flex items-baseline gap-3 px-2 py-1.5 ${mine ? "rounded bg-amber-50 font-bold" : ""}`
      const place = document.createElement("span")
      place.className = "w-6 text-right tabular-nums text-gray-500"
      place.textContent = `${index + 1}.`
      const name = document.createElement("span")
      name.className = "min-w-0 flex-1 truncate"
      name.textContent = entry.name
      const score = document.createElement("span")
      score.className = "font-bold tabular-nums"
      score.textContent = entry.score
      row.append(place, name, score)
      list.appendChild(row)
    })
    note.textContent = top.length ? "Punkte: gefundene Straßen in einem Spiel mit drei Leben, plus ein Bonuspunkt pro übrigem Leben, wenn alle geschafft sind." : "Noch keine Einträge – sei die oder der Erste!"
  }

  hideOverlay() {
    this.overlayTarget.classList.add("hidden")
    this.overlayTarget.classList.remove("flex")
  }

  updateStats() {
    this.scoreTarget.textContent = this.score
    this.streakTarget.textContent = this.streak
    this.bestTarget.textContent = Math.max(this.practice ? this.streak : this.score, this.bestFor(this.game))
    const progress = this.practice ? this.found.size : this.asked
    this.barTarget.style.width = `${this.total ? (progress / this.total) * 100 : 0}%`

    this.livesTarget.replaceChildren(...Array.from({ length: LIVES }, (_, index) => {
      const heart = document.createElement("span")
      heart.className = index < this.lives ? "text-red-500" : "text-gray-600"
      heart.textContent = "♥"
      return heart
    }))
    this.livesTarget.setAttribute("aria-label", `${this.lives} von ${LIVES} Leben`)
  }

  // The question: a small label over the big street name.
  ask(label, text) {
    this.promptLabelTarget.textContent = label
    this.promptTarget.textContent = text
  }

  // The line under the question, coloured by how the last click went; a
  // right or wrong answer also flashes the whole game bar.
  say(text, tone = "neutral") {
    const feedback = this.feedbackTarget
    feedback.textContent = text
    feedback.classList.toggle("text-emerald-400", tone === "good")
    feedback.classList.toggle("text-red-400", tone === "bad")
    feedback.classList.toggle("text-gray-300", tone === "neutral")
    if (tone !== "neutral") this.pop(this.bandTarget, tone === "good" ? "sg-flash-good" : "sg-flash-bad")
  }

  // Restarts a one-shot CSS animation on an element.
  pop(element, className = "sg-pop") {
    element.classList.remove("sg-pop", "sg-flash-good", "sg-flash-bad")
    void element.offsetWidth
    element.classList.add(className)
  }

  // ---- Highlights --------------------------------------------------------

  raise(street, className) {
    street.element.setAttribute("class", this.groupClass(street, className))
    this.streetLayer.appendChild(street.element)
  }

  later(callback, delay) {
    this.timers.push(setTimeout(callback, delay))
  }

  clearTimers() {
    this.timers.forEach(clearTimeout)
    this.timers = []
  }

  showTooltip(text, point, duration) {
    const rect = this.svgTarget.getBoundingClientRect()
    const tooltip = this.tooltipTarget
    tooltip.textContent = text
    tooltip.style.left = `${((point.x - this.view.x) / this.view.w) * rect.width}px`
    tooltip.style.top = `${((point.y - this.view.y) / this.view.h) * rect.height - 10}px`
    tooltip.classList.remove("hidden")
    clearTimeout(this.tooltipTimer)
    if (duration) this.tooltipTimer = setTimeout(() => this.hideTooltip(), duration)
  }

  hideTooltip() {
    clearTimeout(this.tooltipTimer)
    this.tooltipTarget.classList.add("hidden")
  }

  setHover(street) {
    if (this.hovered === street) return
    for (const piece of this.hovered?.whole ?? []) piece.element.classList.remove("sg-hover")
    this.hovered = street
    for (const piece of street?.whole ?? []) {
      piece.element.classList.add("sg-hover")
      this.streetLayer.appendChild(piece.element)
    }
  }

  // ---- View: pan and zoom ------------------------------------------------

  bindMap() {
    const svg = this.svgTarget
    svg.addEventListener("pointerdown", (event) => this.pointerDown(event))
    svg.addEventListener("pointermove", (event) => this.pointerMove(event))
    svg.addEventListener("pointerup", (event) => this.pointerUp(event))
    svg.addEventListener("pointercancel", (event) => this.pointers.delete(event.pointerId))
    svg.addEventListener("pointerleave", () => { if (this.mode === "quiz") this.setHover(null) })
    svg.addEventListener("wheel", (event) => {
      event.preventDefault()
      this.zoomAt(Math.exp(event.deltaY * 0.0015), this.toMap(event))
    }, { passive: false })

    // Keep the same map centre and scale when the element changes size.
    this.resizeObserver = new ResizeObserver(() => { if (this.view) this.setView(this.view.x + this.view.w / 2, this.view.y + this.view.h / 2, this.view.w) })
    this.resizeObserver.observe(svg)
  }

  // The viewBox always has the element's aspect ratio, so one number (map
  // units per pixel) converts between screen and map everywhere.
  setView(centerX, centerY, width) {
    const rect = this.svgTarget.getBoundingClientRect()
    if (!rect.width || !rect.height) return
    const w = Math.min(Math.max(width, MIN_VIEW_WIDTH), this.mapWidth * 2)
    const h = (w * rect.height) / rect.width
    const cx = Math.min(Math.max(centerX, 0), this.mapWidth)
    const cy = Math.min(Math.max(centerY, 0), this.mapHeight)
    this.view = { x: cx - w / 2, y: cy - h / 2, w, h }
    this.scale = w / rect.width
    this.svgTarget.setAttribute("viewBox", `${this.view.x} ${this.view.y} ${w} ${h}`)
    // Labels keep a constant on-screen size.
    this.labelLayer.setAttribute("font-size", 12 * this.scale)
    this.labelLayer.setAttribute("stroke-width", 3 * this.scale)
  }

  fit(bounds, padding = 0.08) {
    const rect = this.svgTarget.getBoundingClientRect()
    if (!rect.width || !rect.height || !Number.isFinite(bounds.minX)) return
    const boxWidth = Math.max(bounds.maxX - bounds.minX, 1)
    const boxHeight = Math.max(bounds.maxY - bounds.minY, 1)
    const width = Math.max(boxWidth, (boxHeight * rect.width) / rect.height) * (1 + 2 * padding)
    this.setView((bounds.minX + bounds.maxX) / 2, (bounds.minY + bounds.maxY) / 2, Math.max(width, 600))
  }

  fitSelection() {
    const active = this.streets.filter((street) => street.active)
    this.fit(this.union((active.length ? active : this.streets).map((street) => street.bounds)))
  }

  zoomAt(factor, point) {
    const width = Math.min(Math.max(this.view.w * factor, MIN_VIEW_WIDTH), this.mapWidth * 2)
    const ratio = width / this.view.w
    const centerX = point.x + (this.view.x + this.view.w / 2 - point.x) * ratio
    const centerY = point.y + (this.view.y + this.view.h / 2 - point.y) * ratio
    this.setView(centerX, centerY, width)
    this.hideTooltip()
  }

  zoomIn() {
    this.zoomAt(0.6, { x: this.view.x + this.view.w / 2, y: this.view.y + this.view.h / 2 })
  }

  zoomOut() {
    this.zoomAt(1 / 0.6, { x: this.view.x + this.view.w / 2, y: this.view.y + this.view.h / 2 })
  }

  toMap(event) {
    const rect = this.svgTarget.getBoundingClientRect()
    return {
      x: this.view.x + (event.clientX - rect.left) * this.scale,
      y: this.view.y + (event.clientY - rect.top) * this.scale
    }
  }

  pointerDown(event) {
    this.svgTarget.setPointerCapture(event.pointerId)
    this.pointers.set(event.pointerId, { x: event.clientX, y: event.clientY })
    // A press only counts as a click if it stays put and stays single-finger.
    this.dragged = this.pointers.size > 1
    this.travel = 0
  }

  pointerMove(event) {
    const previous = this.pointers.get(event.pointerId)
    if (!previous) {
      if (event.pointerType === "mouse") this.hover(event)
      return
    }

    const before = [...this.pointers.values()].map((p) => ({ ...p }))
    previous.x = event.clientX
    previous.y = event.clientY
    const after = [...this.pointers.values()]

    const middle = (points) => ({
      x: points.reduce((sum, p) => sum + p.x, 0) / points.length,
      y: points.reduce((sum, p) => sum + p.y, 0) / points.length
    })
    const from = middle(before)
    const to = middle(after)
    this.travel += Math.hypot(to.x - from.x, to.y - from.y)
    if (this.travel > 6) this.dragged = true
    if (!this.dragged) return

    let width = this.view.w
    if (after.length === 2) {
      const spread = (points) => Math.hypot(points[0].x - points[1].x, points[0].y - points[1].y)
      if (spread(after) > 0) width = this.view.w * (spread(before) / spread(after))
    }
    // Keep the map point under the fingers' midpoint fixed while it moves.
    const rect = this.svgTarget.getBoundingClientRect()
    const anchor = { x: this.view.x + (from.x - rect.left) * this.scale, y: this.view.y + (from.y - rect.top) * this.scale }
    width = Math.min(Math.max(width, MIN_VIEW_WIDTH), this.mapWidth * 2)
    const scale = width / rect.width
    const height = (width * rect.height) / rect.width
    this.setView(anchor.x - (to.x - rect.left) * scale + width / 2, anchor.y - (to.y - rect.top) * scale + height / 2, width)
    this.hideTooltip()
  }

  pointerUp(event) {
    if (!this.pointers.delete(event.pointerId)) return
    if (this.dragged || this.pointers.size > 0) return

    const point = this.toMap(event)
    const street = this.nearest(point, TOLERANCE[event.pointerType] ?? TOLERANCE.mouse)
    if (!street) return this.hideTooltip()

    if (this.mode === "explore") {
      this.setHover(street)
      this.showTooltip(street.name, point)
      const zones = [...new Set(street.whole.flatMap((piece) => piece.zones))].map((index) => this.zones[index].name).join(", ")
      this.ask("Das ist", street.name)
      this.say(zones)
    } else {
      this.setHover(null)
      this.answer(street, point)
    }
  }

  hover(event) {
    if (this.hoverFrame) return
    this.hoverFrame = requestAnimationFrame(() => {
      this.hoverFrame = null
      const point = this.toMap(event)
      const street = this.nearest(point, TOLERANCE.mouse)
      this.setHover(street)
      this.svgTarget.style.cursor = street ? "pointer" : "grab"
      if (this.mode !== "explore") return
      street ? this.showTooltip(street.name, point) : this.hideTooltip()
    })
  }

  // The active street closest to a map point, within a pixel tolerance.
  nearest(point, pixels) {
    const reach = pixels * this.scale
    let best = null
    let bestDistance = reach * reach
    for (const street of this.streets) {
      if (!street.active) continue
      for (const part of street.parts) {
        if (!part.active) continue
        const b = part.bounds
        if (point.x < b.minX - reach || point.x > b.maxX + reach || point.y < b.minY - reach || point.y > b.maxY + reach) continue
        for (const line of part.lines) {
          for (let i = 0; i + 3 < line.length; i += 2) {
            const distance = this.squaredDistance(point, line[i], line[i + 1], line[i + 2], line[i + 3])
            if (distance < bestDistance) {
              bestDistance = distance
              best = street
            }
          }
        }
      }
    }
    return best
  }

  squaredDistance(point, ax, ay, bx, by) {
    const dx = bx - ax
    const dy = by - ay
    const length = dx * dx + dy * dy
    const t = length === 0 ? 0 : Math.min(1, Math.max(0, ((point.x - ax) * dx + (point.y - ay) * dy) / length))
    const x = point.x - ax - t * dx
    const y = point.y - ay - t * dy
    return x * x + y * y
  }
}
