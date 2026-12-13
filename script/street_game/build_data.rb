#!/usr/bin/env ruby
# Builds public/data/street_game.json — the map behind /street-game — from
# OpenStreetMap data (© OpenStreetMap contributors, ODbL).
#
#   ruby script/street_game/build_data.rb [cache_dir]
#
# Raw Overpass responses are kept in cache_dir (default tmp/street_game) and
# only downloaded when missing, so delete a file there to refresh it.
# OVERPASS_URL picks the Overpass instance.

require "json"
require "net/http"
require "fileutils"
require "set"

OVERPASS_URL = ENV.fetch("OVERPASS_URL", "https://maps.mail.ru/osm/tools/overpass/api/interpreter")
CACHE_DIR = ARGV[0] || File.expand_path("../../tmp/street_game", __dir__)
OUTPUT = File.expand_path("../../public/data/street_game.json", __dir__)

NEIGHBOURS = %w[Rum Völs Natters Aldrans Lans Ampass].freeze
# Quarters of the city that are villages of their own, away from the urban
# grid. The game lists them with the neighbouring municipalities.
OUTLYING_QUARTERS = %w[Arzl Igls Kranebitten Vill].freeze
NEIGHBOUR_FILTER = %(relation["boundary"="administrative"]["admin_level"="8"]["name"~"^(#{NEIGHBOURS.join("|")})$"](47.1,11.2,47.4,11.6))
CITY_AREA = %(area["name"="Innsbruck"]["boundary"="administrative"]["admin_level"="6"]->.a)

UNNAMED_TYPES = %w[primary secondary tertiary unclassified residential living_street pedestrian
                   primary_link secondary_link tertiary_link].freeze
QUERIES = {
  "streets" => %([out:json][timeout:120];#{CITY_AREA};way(area.a)["highway"]["name"];out tags geom;),
  # Squares mapped as multipolygons carry their name on the relation.
  "areas" => %([out:json][timeout:120];#{CITY_AREA};relation(area.a)["highway"="pedestrian"]["name"];out geom;),
  "streets2" => %([out:json][timeout:200];#{NEIGHBOUR_FILTER};map_to_area->.b;way(area.b)["highway"]["name"];out tags geom;),
  # The city itself, its cadastral districts (admin_level 9) and the mapped
  # quarters (boundary=place), plus the neighbouring municipalities.
  "zones" => %([out:json][timeout:200];#{CITY_AREA};(relation(4835169);relation(area.a)["boundary"="administrative"]["admin_level"="9"];relation(area.a)["boundary"="place"];#{NEIGHBOUR_FILTER};);out geom;),
  # Roads without a name: the roundabouts, squares and short links that join
  # named streets. Drawn as context, never asked.
  "unnamed" => %([out:json][timeout:200];#{CITY_AREA};way(area.a)["highway"~"^(#{UNNAMED_TYPES.join("|")})$"][!"name"];out tags geom;),
  "unnamed2" => %([out:json][timeout:200];#{NEIGHBOUR_FILTER};map_to_area->.b;way(area.b)["highway"~"^(#{UNNAMED_TYPES.join("|")})$"][!"name"];out tags geom;),
  "water" => %([out:json][timeout:200];way["waterway"="river"]["name"~"^(Inn|Sill)$"](47.19,11.28,47.33,11.50);out geom;)
}.freeze

# Real roads always count. Footways, service roads etc. only when their name
# reads like a street name — that drops "ORF Tirol", bike trails and the like.
ROAD_TYPES = %w[primary secondary tertiary unclassified residential living_street pedestrian
                primary_link secondary_link tertiary_link].to_set.freeze
MINOR_TYPES = %w[footway service cycleway steps].to_set.freeze
# Stretches of a street that are mapped as something else (a forest track at
# its far end, a section under construction). They are only drawn where they
# continue a street that already qualifies.
EXTENSION_TYPES = %w[footway service cycleway steps path track construction].to_set.freeze
MAJOR_TYPES = %w[primary secondary tertiary].to_set.freeze
STREET_NAME = /(stra(ß|ss)e|gasse|gassl|weg|platz|steg|brücke|allee|promenade|ufer|rain|graben|anger|zeile)\z/i

SIMPLIFY_METRES = 2.0
# Streets the geometry files under the wrong quarter, usually because they
# run along a border. Listed here, a street lies in these quarters only.
ZONE_OVERRIDES = {
  "Karl-Kapferer-Straße" => %w[Saggen]
}.freeze
GRID_METRES = 20.0
OLD_TOWN_RADIUS = 100.0
MIN_RUN_METRES = 60
# Pieces of one street that end this close to each other are joined: the gap
# is an unnamed roundabout or junction, not a real break.
BRIDGE_METRES = 60
TOUCH_METRES = 25
# A street is listed in a quarter it merely brushes only from this length on.
MIN_ZONE_METRES = 120
MIN_ZONE_SHARE = 0.15
# Quarters whose outline is pulled out to their streets that lie more than
# OUTLIER_METRES outside it (Perspektivenweg on the Seegrube, far above
# Hungerburg). Only safe where no other quarter lies in that direction.
STRETCHED_QUARTERS = %w[Hungerburg].freeze
OUTLIER_METRES = 200
OUTLIER_MARGIN = 150
ALTSTADT = [ 11.3933, 47.2683 ].freeze

def fetch(name)
  path = File.join(CACHE_DIR, "#{name}.json")
  unless File.exist?(path)
    warn "Downloading #{name}…"
    response = Net::HTTP.post_form(URI(OVERPASS_URL), "data" => QUERIES.fetch(name))
    raise "Overpass #{name}: HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)
    FileUtils.mkdir_p(CACHE_DIR)
    File.write(path, response.body)
  end
  JSON.parse(File.read(path)).fetch("elements")
end

# Joins a relation's outer ways into closed rings of [lon, lat].
def rings(relation)
  segments = relation["members"]
    .select { |m| m["type"] == "way" && m["role"] == "outer" && m["geometry"] }
    .map { |m| m["geometry"].map { |p| [ p["lon"], p["lat"] ] } }
  result = []
  until segments.empty?
    ring = segments.shift
    until ring.first == ring.last
      index = segments.index { |s| s.first == ring.last || s.last == ring.last } or break
      segment = segments.delete_at(index)
      segment = segment.reverse if segment.last == ring.last
      ring.concat(segment.drop(1))
    end
    result << ring
  end
  result
end

def inside?(point, ring)
  x, y = point
  hit = false
  ring.each_cons(2) do |(x1, y1), (x2, y2)|
    hit = !hit if (y1 > y) != (y2 > y) && x < (x2 - x1) * (y - y1) / (y2 - y1) + x1
  end
  hit
end

def segment_distance(point, a, b)
  px, py = point
  ax, ay = a
  dx = b[0] - ax
  dy = b[1] - ay
  length = dx * dx + dy * dy
  t = length.zero? ? 0 : (((px - ax) * dx + (py - ay) * dy) / length).clamp(0, 1)
  Math.hypot(px - ax - t * dx, py - ay - t * dy)
end

def ring_distance(point, ring)
  ring.each_cons(2).map { |a, b| segment_distance(point, a, b) }.min
end

def simplify(points, tolerance)
  return points if points.size < 3
  index, distance = (1...points.size - 1)
    .map { |i| [ i, segment_distance(points[i], points.first, points.last) ] }
    .max_by(&:last)
  return [ points.first, points.last ] if distance <= tolerance
  simplify(points[0..index], tolerance)[0...-1] + simplify(points[index..], tolerance)
end

def convex_hull(points)
  points = points.uniq.sort
  cross = ->(o, a, b) { (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]) }
  build = lambda do |list|
    list.each_with_object([]) do |p, hull|
      hull.pop while hull.size >= 2 && cross.(hull[-2], hull[-1], p) <= 0
      hull << p
    end
  end
  lower = build.(points)
  upper = build.(points.reverse)
  lower[0...-1] + upper[0...-1]
end

zone_relations = fetch("zones")
city = zone_relations.find { |r| r["id"] == 4835169 }
city_ring = rings(city).max_by(&:size)

# Project to metres on a local plane; y grows southwards like the screen.
LAT0 = 47.265
KX = 111_320 * Math.cos(LAT0 * Math::PI / 180)
KY = 110_574
project = ->(lon, lat) { [ lon * KX, -lat * KY ] }
project_ring = ->(ring) { ring.map { |lon, lat| project.(lon, lat) } }

# A plain class, not a Struct: zones are hash keys and get mutated, and
# Structs hash by value.
class Zone
  attr_accessor :name, :group, :rings, :length

  def initialize(name, group, rings)
    @name, @group, @rings, @length = name, group, rings, 0.0
  end
end

quarters = zone_relations
  .select { |r| r.dig("tags", "boundary") == "place" }
  .map do |r|
    name = r["tags"]["name"].sub("Rossau", "Roßau")
    Zone.new(name, OUTLYING_QUARTERS.include?(name) ? "Umgebung" : "Innsbruck", rings(r).map(&project_ring))
  end
cadastral = zone_relations
  .select { |r| r.dig("tags", "admin_level") == "9" }
  .to_h { |r| [ r["tags"]["name"], rings(r).map(&project_ring) ] }
neighbours = zone_relations
  .select { |r| r.dig("tags", "admin_level") == "8" }
  .map { |r| Zone.new(r["tags"]["name"], "Umgebung", rings(r).map(&project_ring)) }

# Two quarters have no polygon of their own in OSM. Sieglanger/Mentlberg is
# the part of Wilten west of the mapped quarter. The old town is what is left
# of the cadastral district "Innsbruck" once the mapped quarters are taken
# out — minus the leftover strips that are not old town at all: the far bank
# of the Inn, the river bank along Saggen, the land beyond the railway
# viaduct. Those strips are narrow, so the old town is taken to be only where
# a circle of OLD_TOWN_RADIUS fits between the neighbouring quarters, the Inn
# and the viaduct (Ing.-Etzel-Straße runs along it). That is worked out once
# on a grid.
crosses = lambda do |a, b, c, d|
  side = ->(p, q, r) { (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0]) }
  (side.(a, b, c) > 0) != (side.(a, b, d) > 0) && (side.(c, d, a) > 0) != (side.(c, d, b) > 0)
end
inn_segments = fetch("water")
  .select { |w| w["tags"]["name"] == "Inn" }
  .flat_map { |w| w["geometry"].map { |p| project.(p["lon"], p["lat"]) }.each_cons(2).to_a }
altstadt = project.(*ALTSTADT)
old_town_bank = ->(point) { inn_segments.count { |c, d| crosses.(point, altstadt, c, d) }.even? }

viaduct_segments = fetch("streets")
  .select { |w| w["tags"]["name"] == "Ing.-Etzel-Straße" }
  .flat_map { |w| w["geometry"].map { |p| project.(p["lon"], p["lat"]) }.each_cons(2).to_a }

old_district = cadastral.fetch("Innsbruck")
walls = (quarters.flat_map(&:rings) + old_district).flat_map { |ring| ring.each_cons(2).to_a } +
  inn_segments + viaduct_segments
grid_x = old_district.flatten(1).map(&:first).min
grid_y = old_district.flatten(1).map(&:last).min
columns = ((old_district.flatten(1).map(&:first).max - grid_x) / GRID_METRES).ceil
rows = ((old_district.flatten(1).map(&:last).max - grid_y) / GRID_METRES).ceil
cell_centre = ->(column, row) { [ grid_x + (column + 0.5) * GRID_METRES, grid_y + (row + 0.5) * GRID_METRES ] }

roomy = []
(0...columns).each do |column|
  (0...rows).each do |row|
    centre = cell_centre.(column, row)
    next unless old_district.any? { |ring| inside?(centre, ring) }
    next if quarters.any? { |z| z.rings.any? { |ring| inside?(centre, ring) } }
    next unless old_town_bank.(centre)
    x, y = centre
    blocked = walls.any? do |a, b|
      next false if (a[0] < x - OLD_TOWN_RADIUS && b[0] < x - OLD_TOWN_RADIUS) || (a[0] > x + OLD_TOWN_RADIUS && b[0] > x + OLD_TOWN_RADIUS)
      next false if (a[1] < y - OLD_TOWN_RADIUS && b[1] < y - OLD_TOWN_RADIUS) || (a[1] > y + OLD_TOWN_RADIUS && b[1] > y + OLD_TOWN_RADIUS)
      segment_distance(centre, a, b) < OLD_TOWN_RADIUS
    end
    roomy << [ column, row ] unless blocked
  end
end

old_town_cells = Set.new
reach = (OLD_TOWN_RADIUS / GRID_METRES).floor
roomy.each do |column, row|
  (-reach..reach).each do |dx|
    (-reach..reach).each do |dy|
      old_town_cells << [ column + dx, row + dy ] if dx * dx + dy * dy <= reach * reach
    end
  end
end
old_town = lambda do |point|
  old_town_cells.include?([ ((point[0] - grid_x) / GRID_METRES).floor, ((point[1] - grid_y) / GRID_METRES).floor ])
end

# The outline of a set of grid cells, with the staircase smoothed away.
outline_of = lambda do |cells, origin_x, origin_y, size, min_corners|
  edges = {}
  cells.each do |column, row|
    corners = [ [ column, row ], [ column + 1, row ], [ column + 1, row + 1 ], [ column, row + 1 ] ]
    [ [ 0, -1 ], [ 1, 0 ], [ 0, 1 ], [ -1, 0 ] ].each_with_index do |(dx, dy), side|
      next if cells.include?([ column + dx, row + dy ])
      (edges[corners[side]] ||= []) << corners[(side + 1) % 4]
    end
  end
  outlines = []
  until edges.empty?
    start = edges.keys.first
    loop_points = [ start ]
    while (targets = edges[loop_points.last])
      target = targets.shift
      edges.delete(loop_points.last) if targets.empty?
      break if target == start
      loop_points << target
    end
    outlines << loop_points
  end
  outlines.select { |corners| corners.size >= min_corners }.map do |corners|
    points = corners.map { |column, row| [ origin_x + column * size, origin_y + row * size ] }
    half = points.size / 2
    points = simplify(points[0..half], size)[0...-1] + simplify(points[half..] + [ points.first ], size)[0...-1]
    2.times do
      points = points.each_index.flat_map do |i|
        a, b = points[i], points[(i + 1) % points.size]
        [ [ a[0] * 0.75 + b[0] * 0.25, a[1] * 0.75 + b[1] * 0.25 ], [ a[0] * 0.25 + b[0] * 0.75, a[1] * 0.25 + b[1] * 0.75 ] ]
      end
    end
    points + [ points.first ]
  end
end
old_town_rings = outline_of.(old_town_cells, grid_x, grid_y, GRID_METRES, 40)

innenstadt = Zone.new("Innenstadt", "Innsbruck", old_town_rings)
sieglanger = Zone.new("Sieglanger/Mentlberg", "Innsbruck", [])
wilten = quarters.find { |z| z.name == "Wilten" }
# Where Wilten's western border runs at a given y; above and below the
# quarter, where its topmost and bottommost corners are.
wilten_ring = wilten.rings.max_by(&:size)
wilten_top, wilten_bottom = wilten_ring.minmax_by(&:last)
wilten_west_at = lambda do |y|
  next wilten_top[0] if y <= wilten_top[1]
  next wilten_bottom[0] if y >= wilten_bottom[1]
  wilten_ring.each_cons(2).filter_map do |a, b|
    a[0] + (y - a[1]) * (b[0] - a[0]) / (b[1] - a[1]) if (a[1] > y) != (b[1] > y)
  end.min
end

# The Inn is a border no quarter crosses, whatever its mapped polygon says
# (Höttinger Au's reaches over to the motorway on the far bank). A point is
# south of the river when a line going north from it crosses the Inn an odd
# number of times; the segments are bucketed by x to keep that quick.
BANK_BUCKET = 200.0
inn_buckets = Hash.new { |hash, key| hash[key] = [] }
inn_segments.each do |a, b|
  low, high = [ a[0], b[0] ].minmax
  ((low / BANK_BUCKET).floor..(high / BANK_BUCKET).floor).each { |bucket| inn_buckets[bucket] << [ a, b ] }
end
south_bank = lambda do |point|
  x, y = point
  inn_buckets[(x / BANK_BUCKET).floor].count do |a, b|
    (a[0] <= x) != (b[0] <= x) && a[1] + (x - a[0]) * (b[1] - a[1]) / (b[0] - a[0]) < y
  end.odd?
end
raise "The old town should be south of the Inn" unless south_bank.(altstadt)

# Which bank each quarter is on, and which ones have a piece on the other.
samples_in = lambda do |rings, step|
  xs = rings.flatten(1).map(&:first)
  ys = rings.flatten(1).map(&:last)
  (xs.min.floor..xs.max).step(step).flat_map do |x|
    (ys.min.floor..ys.max).step(step).filter_map { |y| [ x, y ] if rings.any? { |ring| inside?([ x, y ], ring) } }
  end
end
home_bank = {}
straddling = []
quarters.each do |zone|
  samples = samples_in.(zone.rings, 100)
  south = samples.count(&south_bank)
  home_bank[zone] = south * 2 > samples.size
  straddling << zone if [ south, samples.size - south ].min > samples.size * 0.02
end

# Quarters reaching over the Inn are cut back to their own bank.
straddling.each do |zone|
  size = GRID_METRES
  xs = zone.rings.flatten(1).map(&:first)
  ys = zone.rings.flatten(1).map(&:last)
  cells = Set.new
  (0..((xs.max - xs.min) / size).ceil).each do |column|
    (0..((ys.max - ys.min) / size).ceil).each do |row|
      centre = [ xs.min + (column + 0.5) * size, ys.min + (row + 0.5) * size ]
      cells << [ column, row ] if south_bank.(centre) == home_bank[zone] && zone.rings.any? { |ring| inside?(centre, ring) }
    end
  end
  zone.rings = outline_of.(cells, xs.min, ys.min, size, 40)
  puts "#{zone.name} cut back to the #{home_bank[zone] ? "south" : "north"} bank of the Inn"
end

# Sieglanger/Mentlberg is the city south of the Inn and west of Wilten.
size = GRID_METRES * 2
city_points = project_ring.(city_ring)
west = city_points.map(&:first).min
north = city_points.map(&:last).min
cells = Set.new
(0..((wilten_ring.map(&:first).max - west) / size).floor).each do |column|
  (0..((city_points.map(&:last).max - north) / size).ceil).each do |row|
    centre = [ west + (column + 0.5) * size, north + (row + 0.5) * size ]
    next unless centre[0] < wilten_west_at.(centre[1]) && south_bank.(centre) && inside?(centre, city_points)
    next if quarters.any? { |z| z.rings.any? { |ring| inside?(centre, ring) } }
    cells << [ column, row ]
  end
end
# Only the main body: the city also owns a sliver along the Sill gorge.
bodies = []
until cells.empty?
  body = Set.new
  frontier = [ cells.first ]
  until frontier.empty?
    cell = frontier.pop
    next unless cells.delete?(cell)
    body << cell
    frontier.push([ cell[0] + 1, cell[1] ], [ cell[0] - 1, cell[1] ], [ cell[0], cell[1] + 1 ], [ cell[0], cell[1] - 1 ])
  end
  bodies << body
end
sieglanger_cells = bodies.max_by(&:size)
sieglanger.rings = outline_of.(sieglanger_cells, west, north, size, 8)
in_sieglanger = ->(point) { sieglanger_cells.include?([ ((point[0] - west) / size).floor, ((point[1] - north) / size).floor ]) }

zone_for = lambda do |point, neighbour|
  return neighbour if neighbour
  quarter = quarters.find { |z| z.rings.any? { |ring| inside?(point, ring) } }
  return quarter if quarter && !straddling.include?(quarter)
  south = south_bank.(point)
  return quarter if quarter && home_bank[quarter] == south
  return innenstadt if old_town.(point)
  return sieglanger if in_sieglanger.(point)
  quarters.select { |z| home_bank[z] == south }.min_by { |z| z.rings.map { |ring| ring_distance(point, ring) }.min }
end

Street = Struct.new(:name, :lines, :zone_lengths, :major, :length, :parts)
streets = {}

neighbour_at = ->(point) { neighbours.find { |z| z.rings.any? { |ring| inside?(point, ring) } } }
line_of = ->(way) { way["geometry"].map { |p| project.(p["lon"], p["lat"]) } }

add_line = lambda do |key, line, major|
  street = streets[key] ||= Street.new(key.first, [], {}, false, 0.0)
  street.major ||= major
  street.lines << line
end

touches = lambda do |line, street|
  street.lines.any? do |other|
    [ line.first, line.last ].any? { |p| other.each_cons(2).any? { |a, b| segment_distance(p, a, b) <= TOUCH_METRES } } ||
      [ other.first, other.last ].any? { |p| line.each_cons(2).any? { |a, b| segment_distance(p, a, b) <= TOUCH_METRES } }
  end
end

territory_cache = {}
territory_at = lambda do |point|
  territory_cache[point] ||= inside?(point, city_points) ? :city : (neighbour_at.(point) || :nowhere)
end

seen = Set.new
extensions = []
%w[streets streets2].each do |file|
  fetch(file).each do |way|
    next unless seen.add?(way["id"])
    tags = way["tags"]
    type = tags["highway"]
    name = tags["name"].strip
    next if name.match?(/\A\d+\z/)

    # A way is cut where it leaves the city or a neighbouring municipality:
    # Götzner Landesstraße carries on to Götzens, far off the map.
    line = line_of.(way)
    probes = [ line.first, line[line.size / 2], line.last ].map(&territory_at)
    runs = if probes.uniq.size == 1
      [ [ probes.first, line ] ]
    else
      line.chunk_while { |a, b| territory_at.(a) == territory_at.(b) }.each_cons(2).map { |run, following| run + [ following.first ] }
        .then { |cut| cut + [ line.chunk_while { |a, b| territory_at.(a) == territory_at.(b) }.to_a.last ] }
        .map { |run| [ territory_at.(run.first), run ] }
    end

    runs.each do |territory, run|
      next if territory == :nowhere || run.size < 2
      # A street name is one street within a municipality, but the same name
      # in two municipalities (every village has a Dorfstraße) is two streets.
      key = [ name, territory == :city ? nil : territory ]
      if ROAD_TYPES.include?(type) || (MINOR_TYPES.include?(type) && name.match?(STREET_NAME))
        add_line.(key, run, MAJOR_TYPES.include?(type))
      elsif EXTENSION_TYPES.include?(type)
        extensions << [ key, run ]
      end
    end
  end
end

fetch("areas").each do |relation|
  next unless relation.dig("tags", "highway") == "pedestrian"
  rings(relation).each do |ring|
    add_line.([ relation["tags"]["name"].strip, nil ], project_ring.(ring), false)
  end
end

# Extensions can chain (track after track), so keep going until none attach.
loop do
  attached, extensions = extensions.partition { |key, line| streets[key] && touches.(line, streets[key]) }
  break if attached.empty?
  attached.each { |key, line| add_line.(key, line, false) }
end

# Join the pieces of a street across small gaps. Pieces that already touch
# are grouped first, so only real gaps get a connecting line.
bridges = 0
split = []
streets.each_value do |street|
  groups = street.lines.map { |line| [ line ] }
  merge_where = lambda do |&joins|
    merged = true
    while merged
      merged = false
      groups.each_with_index do |group, i|
        j = ((i + 1)...groups.size).find { |k| joins.(group, groups[k]) } or next
        group.concat(groups.delete_at(j))
        merged = true
        break
      end
    end
  end

  # Ways that meet mid-line share that node, so comparing vertices is enough.
  merge_where.call { |a, b| a.any? { |line| b.any? { |other| !(line & other).empty? } } }

  merge_where.call do |a, b|
    candidates = [ [ a, b ], [ b, a ] ].flat_map do |from, to|
      ends = from.flat_map { |line| [ line.first, line.last ] }
      ends.product(to.flatten(1)).map { |p, q| [ Math.hypot(p[0] - q[0], p[1] - q[1]), p, q ] }
    end
    distance, p, q = candidates.min_by(&:first)
    next false if distance > BRIDGE_METRES
    street.lines << [ p, q ]
    bridges += 1
    true
  end
  split << "#{street.name} (#{groups.size})" if groups.size > 1
end

# Cut every street at the quarter borders, so that picking a quarter shows
# only the stretch of Innrain or Rennweg that is actually inside it.
streets.each do |(_, neighbour), street|
  allowed = ZONE_OVERRIDES[street.name]&.map { |name| quarters.find { |z| z.name == name } || raise("Unknown quarter #{name}") }
  allowed = nil if neighbour
  tagged = street.lines.map do |line|
    line.each_cons(2).map do |a, b|
      zone = zone_for.([ (a[0] + b[0]) / 2, (a[1] + b[1]) / 2 ], neighbour)
      zone = allowed.first if allowed && !allowed.include?(zone)
      [ zone, Math.hypot(b[0] - a[0], b[1] - a[1]) ]
    end
  end
  totals = Hash.new(0.0)
  tagged.flatten(1).each { |zone, length| totals[zone] += length }
  street.length = totals.values.sum

  # A street belongs to every zone it runs through for a meaningful stretch;
  # shorter overhangs count towards the zone most of the street is in.
  top = totals.max_by(&:last).first
  members = totals.select { |zone, length| zone == top || length >= [ MIN_ZONE_METRES, street.length * MIN_ZONE_SHARE ].max }.keys

  street.parts = Hash.new { |hash, zone| hash[zone] = [] }
  street.zone_lengths = Hash.new(0.0)
  street.lines.zip(tagged).each do |line, segments|
    # Runs of consecutive segments in the same zone: [zone, length, first, last].
    runs = segments.each_with_index.chunk_while { |(a, _), (b, _)| a[0] == b[0] }.map do |chunk|
      zone = chunk.first.first[0]
      [ members.include?(zone) ? zone : nil, chunk.sum { |(_, length), _| length }, chunk.first.last, chunk.last.last ]
    end
    # A street following a border flips sides every few metres; fold those
    # slivers, and the overhangs, into the neighbouring run.
    runs.each { |run| run[0] = nil if run[1] < MIN_RUN_METRES && runs.size > 1 }
    runs.each_with_index do |run, i|
      next if run[0]
      before = runs[0...i].reverse.find { |r| r[0] }
      after = runs[(i + 1)..].find { |r| r[0] }
      run[0] = (before || after || [ top ])[0]
    end
    runs.chunk_while { |a, b| a[0] == b[0] }.each do |chunk|
      zone = chunk.first[0]
      street.parts[zone] << line[chunk.first[2]..(chunk.last[3] + 1)]
      street.zone_lengths[zone] += chunk.sum { |run| run[1] }
    end
  end

  # A stretch lying between two stretches of one other quarter (Speckweg
  # dips from Hötting West into Höttinger Au and Hötting and back) goes to
  # that quarter, unless it is the bigger share of the two.
  line_length = ->(line) { line.each_cons(2).sum { |a, b| Math.hypot(b[0] - a[0], b[1] - a[1]) } }
  pieces = street.parts.flat_map { |zone, lines| lines.map { |line| { zone: zone, line: line, length: line_length.(line), nodes: line.to_set } } }
  loop do
    # Pieces of the same quarter that touch form one stretch.
    stretches = []
    pieces.each do |piece|
      joined, stretches = stretches.partition { |group| group.first[:zone] == piece[:zone] && group.any? { |other| other[:nodes].intersect?(piece[:nodes]) } }
      stretches << (joined.flatten(1) << piece)
    end
    totals = pieces.group_by { |piece| piece[:zone] }.transform_values { |list| list.sum { |piece| piece[:length] } }
    swap = stretches.sort_by { |group| group.sum { |piece| piece[:length] } }.filter_map do |group|
      around = stretches.select do |other|
        other.first[:zone] != group.first[:zone] && other.any? { |a| group.any? { |b| a[:nodes].intersect?(b[:nodes]) } }
      end
      zone = around.group_by { |other| other.first[:zone] }.select { |_, list| list.size > 1 }.keys.max_by { |z| totals[z] }
      [ group, zone ] if zone && group.sum { |piece| piece[:length] } < totals[zone]
    end.first
    break unless swap
    swap[0].each { |piece| piece[:zone] = swap[1] }
  end
  street.parts = pieces.group_by { |piece| piece[:zone] }.transform_values { |list| list.map { |piece| piece[:line] } }
  street.zone_lengths = pieces.group_by { |piece| piece[:zone] }.transform_values { |list| list.sum { |piece| piece[:length] } }
  street.zone_lengths.each { |zone, length| zone.length += length }
end


# Streets on the mountainside lie outside every mapped quarter and are filed
# under the nearest one. For the quarters listed, the outline is stretched to take them in: the outer
# ring is cut open between the two points where tangents from the stray
# streets touch it, and led around the streets instead.
STRETCHED_QUARTERS.each do |name|
  zone = quarters.find { |z| z.name == name } || raise("Unknown quarter #{name}")
  ring = zone.rings.max_by(&:size)
  strays = streets.values.flat_map { |s| s.parts.fetch(zone, []).flatten(1) }.select do |point|
    ring_distance(point, ring) > OUTLIER_METRES && quarters.none? { |q| q.rings.any? { |r| inside?(point, r) } } &&
      !old_town.(point)
  end
  next if strays.empty?

  blob = strays.flat_map do |x, y|
    8.times.map { |i| [ x + OUTLIER_MARGIN * Math.cos(i * Math::PI / 4), y + OUTLIER_MARGIN * Math.sin(i * Math::PI / 4) ] }
  end
  open_ring = ring[0...-1]
  hull = convex_hull(blob + open_ring)
  on_ring = hull.map { |point| open_ring.include?(point) }
  next if on_ring.all? || on_ring.none?

  # Rotate the hull so that it starts with its run of blob points.
  start = (0...hull.size).find { |i| !on_ring[i] && on_ring[i - 1] }
  hull = hull.rotate(start)
  detour = hull.take_while { |point| !open_ring.include?(point) }
  from = open_ring.index(hull.last)
  to = open_ring.index(hull[detour.size])
  centre = [ strays.sum(&:first) / strays.size, strays.sum(&:last) / strays.size ]
  # The ring splits into two paths between the tangent points; the one facing
  # the stray streets is the one that goes.
  paths = [ open_ring.rotate(to), open_ring.rotate(from).reverse ].map do |list|
    stop = list.index(list == open_ring.rotate(to) ? open_ring[from] : open_ring[to])
    list[0..stop]
  end
  keep = paths.max_by { |path| mid = path[path.size / 2]; Math.hypot(mid[0] - centre[0], mid[1] - centre[1]) }
  keep = keep.reverse unless keep.first == open_ring[to]
  zone.rings[zone.rings.index(ring)] = keep + [ open_ring[from] ].reject { |point| keep.last == point } + detour + [ keep.first ]
  puts "Outline of #{zone.name} stretched around #{strays.size} stray points"
end

# The two derived zones first so the mapped polygons are painted over them.
zones = ([ innenstadt, sieglanger ] + quarters.sort_by(&:name) + neighbours.sort_by(&:name))
  .select { |z| z.length.positive? }

all_points = streets.values.flat_map { |s| s.lines.flatten(1) }
margin = 400
min_x = all_points.map(&:first).min - margin
min_y = all_points.map(&:last).min - margin
width = (all_points.map(&:first).max + margin - min_x).ceil
height = (all_points.map(&:last).max + margin - min_y).ceil

pack = lambda do |line, tolerance = SIMPLIFY_METRES|
  simplify(line, tolerance).flat_map { |x, y| [ (x - min_x).round, (y - min_y).round ] }
end

clip = lambda do |line|
  line.select { |x, y| x.between?(min_x - 2000, min_x + width + 2000) && y.between?(min_y - 2000, min_y + height + 2000) }
end

# Street centroids drive the zone label so it sits on the built-up part
# rather than in the middle of a mountainside.
label_for = lambda do |zone|
  points = streets.values.flat_map { |s| s.parts.fetch(zone, []).map { |l| l[l.size / 2] } }
  [ points.sum(&:first) / points.size - min_x, points.sum(&:last) / points.size - min_y ].map(&:round)
end

# Unnamed roads are kept where they hang on to a drawn street, directly or
# through another unnamed road, and are not long enough to be a street of
# their own.
node_key = ->(point) { point.map { |v| v.round(1) } }
street_nodes = streets.values.flat_map { |s| s.lines.flatten(1) }.to_set(&node_key)
pending = (fetch("unnamed") + fetch("unnamed2")).map(&line_of)
links = []
loop do
  attached, pending = pending.partition { |line| line.any? { |point| street_nodes.include?(node_key.(point)) } }
  break if attached.empty?
  attached.each { |line| street_nodes.merge(line.map(&node_key)) }
  links.concat(attached)
end
puts "#{links.size} unnamed connecting roads kept, #{pending.size} dropped"

data = {
  attribution: "© OpenStreetMap contributors",
  width: width,
  height: height,
  zones: zones.map do |zone|
    {
      name: zone.name,
      group: zone.group,
      label: label_for.(zone),
      rings: zone.rings.map { |ring| pack.(ring, 6.0) }
    }
  end,
  city: pack.(project_ring.(city_ring), 6.0),
  water: fetch("water").map do |way|
    { name: way["tags"]["name"], line: pack.(clip.(way["geometry"].map { |p| project.(p["lon"], p["lat"]) }), 4.0) }
  end.reject { |w| w[:line].size < 4 },
  links: links.map { |line| pack.(line) },
  streets: streets.values.sort_by(&:name).map do |street|
    {
      n: street.name,
      m: street.major ? 1 : 0,
      # One entry per zone the street runs through: [zone index, lines].
      p: street.parts.map { |zone, lines| [ zones.index(zone), lines.map { |line| pack.(line) } ] }.sort_by(&:first)
    }
  end
}

FileUtils.mkdir_p(File.dirname(OUTPUT))
File.write(OUTPUT, JSON.generate(data))

warn "#{bridges} gaps bridged"
warn "#{split.size} streets still in separate pieces: #{split.join(", ")}"
warn "#{streets.size} streets, #{zones.size} zones, #{File.size(OUTPUT) / 1024} kB → #{OUTPUT}"
zones.each { |z| warn format("  %-24s %4d streets", z.name, streets.values.count { |s| s.zone_lengths.key?(z) }) }
