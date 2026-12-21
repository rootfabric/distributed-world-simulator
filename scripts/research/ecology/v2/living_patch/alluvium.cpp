// M17. 80 m parcels. Horizontal units 2 cm, elevations and plant heights in cm, water in mm.
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <iostream>
#include <queue>
#include <sstream>
#include <stdexcept>
#include <vector>
using namespace std;
using U = uint32_t;
constexpr int P = 10000, N = 250000, R = 400000, stride = 512;
constexpr int opt[] = {255, 320, 485, 550, 710, 780};
struct Seed {
    int k, f, g, end, tolerance;
};
struct Soil {
    int wet, water, soil, humus, wood, shade, brush, grass[4], flowers, roots, top;
    Seed bank[4];
    int height, depth, downstream, incoming, catchment, capacity, surface, discharge, flood, sediment;
    int original, aquifer, spring, width, reeds, steppe, aquatic, peak;
};
struct Plant {
    int kind, x, z, gene, age, mass, height, radius, stress, depth, id, dx, dz, limbs[8], forks[8],
        family, twigs[8];
};
struct Block {
    Soil land[25];
    vector<Plant> plants;
};
struct Header {
    int schema = 1701, seed, tick, births, deaths, clones, stock, dry, bare, bank, cross, wind, shed,
        sprouts, pairs, rare, disease, losses, drainage, flow;
    int64_t initial, precipitation, evaporated, exported, erosion, deposited;
    int moving, protection, revisions, rerouted;
} s;
static_assert(sizeof(Header) == 144 && sizeof(Soil) == 208 && sizeof(Plant) == 152);
Block blocks[P];
int dirty[P];
// Counts are reset only for the lineages resident in the current parcel.
int nf[2][N + 1];

U mix(U x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    return x ^ (x >> 16);
}
int sq(int x) { return x * x; }
int parcel(int x, int z) { return x / 4000 + 100 * (z / 4000); }
int slot(int x, int z) { return x / 800 % 5 + 5 * (z / 800 % 5); }
Soil &cell(int x, int z) { return blocks[parcel(x, z)].land[slot(x, z)]; }
int shift(int &a, int &b, int n) {
    n = min(a, n);
    a -= n;
    b += n;
    return n;
}

// Continuous hashed lattice noise, with no repeating map-sized tile.
double terrain(double x, double z, int scale, U seed) {
    x /= scale;
    z /= scale;
    int i = int(floor(x)), j = int(floor(z));
    x -= i;
    z -= j;
    x = x * x * (3 - 2 * x);
    z = z * z * (3 - 2 * z);
    auto val = [&](int a, int b) {
        return double(mix(seed + a * 571u + b * 33013u) % 20001) / 10000 - 1.;
    };
    return (1 - z) * ((1 - x) * val(i, j) + x * val(i + 1, j)) +
           z * ((1 - x) * val(i, j + 1) + x * val(i + 1, j + 1));
}
Soil &site(int i) { return cell(i % 500 * 800, i / 500 * 800); }
void drainageGraph() {
    // Priority flood from open edges. Reverse visitation accumulates contributing areas.
    using Node = pair<int, int>;
    priority_queue<Node, vector<Node>, greater<Node>> frontier;
    vector<int> order;
    for (int i = 0; i < N; i++) {
        auto &c = site(i);
        c.capacity = 0;
        c.downstream = -1;
        c.catchment = 1;
        if (i % 500 == 0 || i % 500 == 499 || i / 500 == 0 || i / 500 == 499) {
            c.downstream = i;
            frontier.emplace(c.height, i);
        }
    }
    while (!frontier.empty()) {
        auto [level, i] = frontier.top();
        frontier.pop();
        order.push_back(i);
        for (int dz = -1; dz <= 1; dz++)
            for (int dx = -1; dx <= 1; dx++) {
                int x = i % 500 + dx, z = i / 500 + dz;
                if (unsigned(x) >= 500 || unsigned(z) >= 500)
                    continue;
                int j = x + 500 * z;
                auto &c = site(j);
                if (c.downstream >= 0)
                    continue;
                c.downstream = i;
                c.capacity = max(0, level - c.height) * 10; // cm to mm
                frontier.emplace(max(level, c.height), j);
            }
    }
    for (auto it = order.rbegin(); it != order.rend(); ++it) {
        auto &c = site(*it);
        if (c.downstream != *it)
            site(c.downstream).catchment += c.catchment;
    }
}
// Move the bed in centimetres after enough fine sediment has accumulated.
void reshape() {
    vector<int> previous(N);
    for (int i = 0; i < N; i++) {
        auto &c = site(i);
        previous[i] = c.downstream;
        c.height = c.original + c.sediment / 2;
    }
    drainageGraph();
    for (int i = 0; i < N; i++)
        s.rerouted += previous[i] != site(i).downstream;
    ++s.revisions;
    for (int b = 0; b < P; b++)
        dirty[b] |= 2;
}
void water(Soil &c, int phase, int b, U r) {
    int rain = s.dry ? 0 : max(0, 8 + c.wet / 34 + int(7 * sin(phase * .01636)) + int(r % 9) - 4);
    s.precipitation += rain;
    int surfaceFlow = c.incoming;
    int supply = c.surface + c.incoming + rain;
    c.incoming = 0;
    int demand = max(1, 11 + c.roots / 175 - c.shade / 180 + (phase >= 96 && phase < 240 ? 6 : 0));
    int loss = min(supply, demand);
    supply -= loss;
    int uptake = min(c.water, demand - loss);
    c.water -= uptake;
    s.evaporated += loss + uptake;
    // Living roots open infiltration paths and bind material against scour.
    int binding = s.protection ? min(22, (c.roots + c.reeds * 2 + c.steppe) / 45) : 0;
    int infiltrate = min({supply, 1000 - c.water, 11 + c.depth / 49 + binding / 3,
                          rain + min(9 + binding / 4, surfaceFlow / 10 + c.surface / 40)});
    c.water += infiltrate;
    supply -= infiltrate;
    int base = max(0, c.water - (92 + c.depth / 3)) / 24;
    c.water -= base;
    c.aquifer += base;
    // Delayed groundwater release. Shallow soils and valleys drain first.
    int threshold = 60 + c.depth / 5;
    int release = min(c.aquifer, c.aquifer / 45 + max(0, c.aquifer - threshold) / 6);
    c.aquifer -= release;
    c.spring = 0;
    auto &below = site(c.downstream);
    if (&below != &c && c.height > below.height + 18 && release > 3) {
        int seep = release / 3;
        below.aquifer += seep;
        release -= seep;
        dirty[parcel(c.downstream % 500 * 800, c.downstream / 500 * 800)] |= 2;
    }
    if (c.catchment >= 40 && release >= 9 && c.aquifer > threshold && c.surface < 55 &&
        c.capacity < 200)
        c.spring = release;
    supply += release;
    int hold = s.drainage ? c.capacity : 0;
    int excess = max(0, supply - hold);
    // Water above the spill level drains over successive updates.
    c.surface = supply - excess + min(520, excess / 6);
    int out = supply - c.surface;
    c.discharge = out;
    c.peak = max(out, c.peak - c.peak / 12 - 1);
    // Hydraulic width in centimetres. Bank expansion follows sustained discharge.
    int width = clamp(int(12 * sqrt(double(c.peak))), 0, 3200);
    c.width = (7 * c.width + width) / 8;
    c.flood = clamp(c.flood + (c.surface >= 55 ? 4 : -1), 0, 96);
    if (!out)
        return;
    if (!s.drainage || &site(c.downstream) == &c) {
        s.exported += out;
        return;
    }
    int j = c.downstream;
    auto &dest = site(j);
    auto send = [&](int id, int amount) {
        site(id).incoming += amount;
        dirty[parcel(id % 500 * 800, id / 500 * 800)] |= 2;
    };
    // Overtopping can wet adjacent lower terraces. Always follow a strict fall.
    if (out > 850 && c.capacity == 0 && c.width > 320) {
        int x = (b % 100) * 5 + int((&c - blocks[b].land) % 5);
        int z = (b / 100) * 5 + int((&c - blocks[b].land) / 5);
        for (int delta : {-1, 1, -500, 500}) {
            int k = x + 500 * z + delta;
            if (unsigned(k) >= N || abs(k % 500 - x) > 1 || k == j)
                continue;
            auto &bank = site(k);
            if (bank.height + bank.capacity / 10 < c.height && bank.height > dest.height &&
                bank.height + 100 > c.height) {
                int spill = min(50 + c.width / 12, out / 22);
                send(k, spill);
                out -= spill;
            }
        }
    }
    send(j, out);
    ++s.flow;
    if (out > 55 + binding * 5 && c.height > dest.height + 4 && c.soil > 200 && c.depth > 170 &&
        dest.soil + dest.humus + dest.wood + dest.roots < 2400 && dest.depth < 970 &&
        mix(r + 71) % (7 + binding * 2) == 0) {
        --c.soil;
        --c.depth;
        --c.sediment;
        ++dest.humus;
        ++dest.depth;
        ++dest.sediment;
        ++s.erosion;
        ++s.deposited;
    }
}
void init(int seed, string mode) {
    s.seed = seed;
    s.moving = mode != "fixed";
    s.protection = mode != "unbound";
    s.disease = mode != "healthy";
    s.drainage = mode != "closed";
    s.bank = mode != "short";
    s.cross = mode != "self";
    s.bare = mode == "bare";
    s.rare = mode != "control";
    for (int z = 0; z < R; z += 800)
        for (int x = 0; x < R; x += 800) {
            auto &c = cell(x, z);
            U h = mix(seed + x + z * 379u);
            double u = x + 400, v = z + 400;
            double ridge = terrain(u, v, 86700, seed + 4);
            double valley = terrain(u, v, 32700, seed + 11);
            c.height = int(3200 * ridge + 1120 * valley + 310 * terrain(u, v, 11300, seed + 2) +
                           54 * terrain(u, v, 3740, seed + 9) + .027 * (200000 - v));
            c.depth = clamp(int(552 - 320 * ridge + 240 * terrain(u, v, 49100, seed + 3) -
                                145 * valley + 110 * terrain(u, v, 12500, seed + 7)),
                            100, 960);
            c.wet = clamp(int(480 - 205 * ridge + 275 * terrain(u, v, 41800, seed + 5) +
                              110 * terrain(u, v, 11900, seed + 1) + int(h % 65) - 32),
                          55, 962);
            c.water = c.wet;
            s.initial += c.water;
            c.original = c.height;
            c.soil = 520 + c.depth;
            c.grass[0] = max(0, 540 - c.wet) / 4;
            c.grass[1] = 126;
            c.grass[2] = max(0, c.wet - 495) / 4;
            s.stock += c.soil + c.grass[0] + c.grass[1] + c.grass[2];
            if (!s.bare && (x < 3200 || h % 641 == 0)) {
                int k = clamp((c.wet - 185) / 222, 0, 2) * 2 + 1;
                int f = x / 800 + 500 * (z / 800) + 1;
                for (int j = 0; j < 4; j++)
                    c.bank[j] = {k + (j & 1) + (j / 2) * 6, f, int(mix(h + j) % 81) - 40,
                                 s.bank ? 204800 : 3072, int(mix(h + j + 17) % 81) - 40};
            }
        }
    drainageGraph();
}
int light(Soil &c) { return 1000 - c.shade; }
void update(int b, int dt) {
    auto &a = blocks[b];
    dirty[b] = true;
    int ox = b % 100 * 4000, oz = b / 100 * 4000;
    U h = mix(s.seed + s.tick * 977u + b * 137u);
    int phase = (s.tick / 32) % 384;

    int wx = mix(s.tick / stride + U(s.seed)) % R, wz = mix(s.tick / stride + U(s.seed) + 7919) % R;
    bool storm = s.tick / stride % 3 == 0 && abs(ox + 2000 - wx) < 5300 && abs(oz + 2000 - wz) < 5300;
    int count[12] = {}, donor[12] = {};
    for (auto &p : a.plants)
        nf[p.kind > 6][p.family] = 0;
    for (auto &p : a.plants) {
        int k = p.kind - 1;
        if (p.mass >= (k < 6 ? 60 : 14)) {
            if (mix(p.id + h) % ++count[k] == 0)
                donor[k] = p.id;
            ++nf[p.kind > 6][p.family];
        }
    }
    // Reservoir sample of flowering neighbours per guild.
    int traits[12] = {}, resistance[12] = {};
    for (auto &p : a.plants)
        if (donor[p.kind - 1] == p.id) {
            traits[p.kind - 1] = p.gene;
            resistance[p.kind - 1] = p.depth;
        }
    int keep = 0;
    for (auto &p : a.plants) {
        auto &c = a.land[slot(p.x, p.z)];
        int k = p.kind - 1, j = k % 6;
        bool tree = k < 6;
        U r = mix(h + p.id * 73u);
        int sun = tree && p.height + 180 >= c.top ? 1000 : light(c);
        bool poor = c.surface > 220 || (c.flood > 42 && j < 4) ||
                    (tree && (c.water > 945 || c.water < 90)) ||
                    abs(c.water - opt[j] - p.gene) > (j >= 4 ? 280 : 245) || sun < (j % 2 ? 55 : 200) ||
                    !c.soil;
        p.stress = max(0, p.stress + (poor ? dt : -dt));
        p.age += dt;
        bool fallen = storm && p.height > 700 && sq(p.x - wx) + sq(p.z - wz) < sq(2500) && r % 100 < 65;
        // A local outbreak affects related hosts in a parcel during a single integration window.
        bool infected = s.disease && h % 89 == 0 && nf[!tree][p.family] >= 3 &&
                        mix(p.family + h) % 4 == 0 && int(r % 100) < 40 - p.depth / 2;
        if (infected)
            ++s.losses;
        if (infected || fallen ||
            p.age > (tree ? 2480 : 940) + p.gene * 3 + p.depth * 4 + int(mix(p.id) % 830) ||
            p.stress > (tree ? 128 : 96)) {
            if (fallen)
                s.wind++;
            (tree ? c.wood : c.humus) += p.mass;
            ++s.deaths;
            continue;
        }
        if (!poor)
            shift(c.soil, p.mass,
                  min((tree ? dt : dt / 4), max(0, (tree ? 180 : 30) + p.gene / 8 - p.mass)));
        if (phase >= 224 && phase < 288 && j != 0 && j != 3 && p.mass > 20)
            shift(p.mass, c.humus, 1);
        p.height = p.mass * (tree ? (j == 0 || j == 3 ? 10 : 8) : 5) * (100 - p.depth / 8) / 100;
        p.radius = p.mass * (tree ? 2 : 4);
        if (tree && p.age % 32 == 0) {
            int axis = (p.age / 32 + p.id) % 8;
            constexpr int u[] = {1, 1, 0, -1, -1, -1, 0, 1}, v[] = {0, 1, 1, 1, 0, -1, -1, -1};
            auto &n = cell(clamp(p.x + 800 * u[axis], 0, R - 1), clamp(p.z + 800 * v[axis], 0, R - 1));
            int target = poor ? 0 : n.top > p.height ? max(10, 100 - n.shade / 10) : 100;
            int &limb = p.limbs[axis];
            limb = clamp(target, max(0, limb - 30), min(100, limb + 38));
            p.dx = clamp(p.dx + u[axis] * (limb - 60) / 5, -90, 90);
            p.dz = clamp(p.dz + v[axis] * (limb - 60) / 5, -90, 90);
            for (int i = 0; i < 2; i++) {
                int &pair = p.forks[axis], bit = i * 8, old = pair >> bit & 255;
                int len = clamp(old + (limb < 30 || target < int((r >> bit) % 55) ? -35 : 22), 0, 100);
                if (old && !len) {
                    s.shed++;
                    shift(p.mass, c.humus, min(1, max(0, p.mass - 16)));
                }
                pair = (pair & ~(255 << bit)) | (len << bit);
                for (int t = 0; t < 2; t++) {
                    int &tips = p.twigs[axis], off = bit + t * 4, prev = tips >> off & 15;
                    int tip = clamp(prev + (len < 40 || poor ? -4 : int((r >> off) % 5)), 0, 15);
                    tips = (tips & ~(15 << off)) | (tip << off);
                }
            }
        }
        if (!poor && p.mass >= (tree ? 60 : 14) && phase >= 64 && phase < 320 && r % 5 == 0) {
            bool clone = !tree && r % 3 == 0;
            int reach = clone ? 470 : (r % 8 ? 4900 : 18500);
            int x = p.x + int(mix(r + 1) % (2 * reach)) - reach,
                z = p.z + int(mix(r + 2) % (2 * reach)) - reach;
            if (unsigned(x) < R && unsigned(z) < R) {
                auto &dest = cell(x, z);
                auto &seed = dest.bank[(tree ? 0 : 2) + (j & 1)];
                bool foreign = seed.end > s.tick && seed.f != p.family;
                // Local negative frequency dependence: lower establishment near related adults.
                int relatives = nf[!tree][p.family];
                bool crowded = s.rare && relatives > 2 && mix(r + 13) % relatives >= 2;
                if (!crowded && abs((dest.wet + dest.water) / 2 - opt[j] - p.gene) < 242 &&
                    (!foreign || !s.rare || mix(r + 7) % max(2, nf[p.kind > 6][p.family]) == 0)) {
                    bool paired = s.cross && !clone && donor[k] && donor[k] != p.id;
                    int g = paired ? (p.gene + traits[k]) / 2 : p.gene;
                    if (paired)
                        s.pairs++;
                    if (clone)
                        s.clones++;
                    else
                        g = clamp(g + int(mix(r + 3) % 13) - 6, -60, 60);
                    int tol = paired ? (p.depth + resistance[k]) / 2 : p.depth;
                    if (!clone)
                        tol = clamp(tol + int(mix(r + 51) % 11) - 5, -60, 60);
                    seed = {p.kind, p.family, g, s.tick + (s.bank ? 204800 : 3072), tol};
                    dirty[parcel(x, z)] |= 2;
                }
            }
        }
        if (&a.plants[keep] != &p)
            a.plants[keep] = p;
        keep++;
    }
    a.plants.resize(keep);
    for (auto &c : a.land) {
        c.shade = c.brush = c.top = c.roots = 0;
    }
    for (auto &p : a.plants) {
        auto &c = a.land[slot(p.x, p.z)];
        c.roots += p.mass;
        if (p.kind <= 6) {
            c.top = max(c.top, p.height);
            c.shade = min(
                945, c.shade + p.radius * (phase >= 288 && p.kind != 1 && p.kind != 4 ? 5 : 11) / 10);
        } else
            c.brush += p.mass;
    }
    for (int i = 0; i < 25; i++) {
        auto &c = a.land[i];
        U r = mix(h + i);
        water(c, phase, b, r);
        shift(c.wood, c.humus, dt / 2);
        shift(c.humus, c.soil, dt * 2);
        int l = max(36, light(c) - c.brush), w = c.water;
        int target[] = {max(0, 530 - w) * l / 2100, max(0, 420 - abs(w - 500)) * l / 2300,
                        max(0, w - 525) * l / 1700, max(0, w - 320) * max(0, 670 - l) / 2100};
        auto grow = [&](int &m, int goal) {
            if (m < goal)
                shift(c.soil, m, min(7, goal - m));
            else
                shift(m, c.humus, min(8, m - goal));
        };
        grow(c.reeds, c.flood > 8 && c.surface < 480 && w > 580 ? min(120, l / 7) : 0);
        grow(c.aquatic,
             c.surface >= 160 && c.surface < 2200 && c.discharge < 2200 ? min(85, l / 10) : 0);
        grow(c.steppe, c.surface < 30 && w < 430 ? min(100, (430 - w) * l / 2400) : 0);
        if (c.surface > 200)
            fill_n(target, 4, 0);
        else if (c.flood > 12)
            target[2] = max(target[2], min(185, c.flood * 2));
        c.flowers = 0;
        for (int j = 0; j < 4; j++) {
            int &m = c.grass[j];
            if (m < target[j])
                shift(c.soil, m, min(dt, target[j] - m));
            else
                shift(m, c.humus, min(dt, m - target[j]));
            if (m > 18 && (phase + 384 - j * 38) % 384 < 75)
                c.flowers |= 1 << j;
        }
        int q = (s.tick / stride + i) % 4;
        auto &seed = c.bank[q];
        if (!seed.k || seed.end < s.tick || c.soil < 4)
            continue;
        bool tree = q < 2;
        if (c.surface > 135 || (c.flood > 28 && (seed.k - 1) % 6 < 4))
            continue;
        if (tree && (c.depth < ((seed.k <= 2) ? 325 : 395) - seed.tolerance ||
                     c.water > 925 + seed.tolerance / 2 ||
                     c.water < ((seed.k <= 2) ? 90 : 144) - seed.tolerance / 2))
            continue;
        if (!tree && (c.depth < 285 || c.water > 972))
            continue;
        if (abs(c.water - opt[(seed.k - 1) % 6] - seed.g) > 188 || l < ((q & 1) ? 70 : 320) ||
            ((q & 1) && l > 780 && r % 6))
            continue;
        int x = ox + i % 5 * 800 + r % 800, z = oz + i / 5 * 800 + mix(r) % 800;
        int spacing = tree ? (c.depth < 480 ? 610 : 405) : 250;
        bool free = true;
        for (int zz = max(0, z - spacing) / 4000; zz <= min(R - 1, z + spacing) / 4000 && free; zz++)
            for (int xx = max(0, x - spacing) / 4000; xx <= min(R - 1, x + spacing) / 4000 && free;
                 xx++)
                for (auto &n : blocks[xx + zz * 100].plants)
                    if ((n.kind <= 6) == tree && sq(n.x - x) + sq(n.z - z) < sq(spacing)) {
                        free = false;
                        break;
                    }
        if (!free) {
            if (r % 5 == 0)
                seed = {};
            continue;
        }
        Plant p{};
        p.kind = seed.k;
        p.family = seed.f;
        p.gene = seed.g;
        p.depth = seed.tolerance;
        p.x = x;
        p.z = z;
        p.id = ++s.births;
        if (seed.end - s.tick < 204800 - 12288 && s.bank)
            ++s.sprouts;
        shift(c.soil, p.mass, 4);
        a.plants.push_back(p);
        seed = {};
    }
}

// A live client only needs the first 20 counters. Update the crown union by
// reference counts so an overlapping neighbour still covers its pixels.
struct ViewStats {
    int values[20] = {};
    vector<unsigned short> cover;
    void apply(const Block &a, int sign) {
        bool trees[25] = {}, bushes[25] = {};
        for (const auto &p : a.plants) {
            int i = slot(p.x, p.z);
            if (p.kind > 6)
                bushes[i] = true;
            else if (p.mass < 16) {
                values[16] += sign;
                continue;
            }
            values[p.kind - 1] += sign;
            if (p.kind > 6 || p.height < 500)
                continue;
            trees[i] = true;
            int x = p.x + p.dx, z = p.z + p.dz, r = p.radius;
            for (int j = max(0, (z - r) / 100); j <= min(3999, (z + r) / 100); ++j)
                for (int k = max(0, (x - r) / 100); k <= min(3999, (x + r) / 100); ++k)
                    if (sq(j * 100 + 50 - z) + sq(k * 100 + 50 - x) <= sq(r)) {
                        auto &n = cover[k + j * 4000];
                        if (sign > 0) {
                            if (!n++)
                                ++values[18];
                        } else if (!--n)
                            --values[18];
                    }
        }
        for (int i = 0; i < 25; i++) {
            auto &c = a.land[i];
            int mass = 0;
            for (int j = 0; j < 4; j++) {
                mass += c.grass[j];
                values[12 + j] += sign * c.grass[j];
                values[19] += sign * ((c.flowers >> j) & 1);
            }
            if (trees[i] && bushes[i] && mass >= 5)
                values[17] += sign;
        }
    }
    void reset() {
        cover.assign(16000000, 0);
        fill_n(values, 20, 0);
        for (auto &b : blocks)
            apply(b, 1);
    }
    void report(ostream &out) {
        out << s.tick;
        for (int v : values)
            out << ',' << v;
        out << '\n';
    }
};

void step(ViewStats *view = nullptr) {
    int lane = s.tick % stride;
    for (int b = lane; b < P; b += stride) {
        if (view)
            view->apply(blocks[b], -1);
        update(b, 16);
        if (view)
            view->apply(blocks[b], 1);
    }
    ++s.tick;
    if (s.moving && s.tick % 32768 == 0)
        reshape();
}
template <class T> void put(ostream &o, const T &x) { o.write((const char *)&x, sizeof(x)); }
template <class T> void getbin(istream &in, T &x) {
    if (!in.read((char *)&x, sizeof(x)))
        throw runtime_error("short read");
}
void writeState(ostream &o, bool delta = false) {
    put(o, s);
    for (int b = 0; b < P; b++)
        if (!delta || dirty[b]) {
            auto &a = blocks[b];
            put(o, b);
            bool soilOnly = delta && dirty[b] == 2;
            put(o, soilOnly ? -1 : int(a.plants.size()));
            put(o, a.land);
            if (soilOnly)
                continue;
            for (auto &p : a.plants)
                put(o, p);
        }
    put(o, -1);
    if (!o)
        throw runtime_error("write");
}
void check(bool report, ostream &log = cout) {
    int meadow = 0, scrub = 0, mixed = 0, marsh = 0;
    int64_t groundwater = 0, balance = 0, reed = 0, steppe = 0, aquatic = 0;
    int springs = 0, cut = 0, fill = 0, broad = 0;
    int64_t stored = 0, pools = 0, pending = 0;
    int lakes = 0, channels = 0, flooded = 0, riparian = 0;
    long long stock = 0;
    int trees[6] = {}, bush[6] = {}, grass[4] = {}, young = 0, layers = 0, flowers = 0, old = 0,
        cover = 0, bank = 0, multi = 0;
    vector<int> fam(N + 1), clan(N + 1), mask(report ? 16000000 : 0);
    for (int b = 0; b < P; b++) {
        auto &a = blocks[b];
        int canopy[25] = {}, under[25] = {}, ages[25] = {};
        if (a.plants.size() > 1024)
            throw runtime_error("capacity");
        for (auto &p : a.plants) {
            if (p.kind < 1 || p.kind > 12 || unsigned(p.x) >= R || unsigned(p.z) >= R ||
                parcel(p.x, p.z) != b || p.mass < 1 || p.mass > 200 || p.family < 1 || p.family > N ||
                p.gene < -60 || p.gene > 60 || unsigned(p.age) > 4000 || p.depth < -60 ||
                p.depth > 60 || unsigned(p.radius) > 450 || unsigned(p.height) > 2100 ||
                unsigned(p.stress) > 150 || p.id < 1 || p.id > s.births || p.dx < -90 || p.dx > 90 ||
                p.dz < -90 || p.dz > 90)
                throw runtime_error("plant");
            for (int j = 0; j < 8; j++)
                if (unsigned(p.limbs[j]) > 100 || unsigned(p.forks[j]) > 65535 ||
                    unsigned(p.twigs[j]) > 65535)
                    throw runtime_error("limb");
            stock += p.mass;
            int i = slot(p.x, p.z);
            if (p.kind > 6) {
                clan[p.family]++;
                bush[p.kind - 7]++;
                under[i]++;
                continue;
            }
            fam[p.family]++;
            if (p.mass < 16) {
                young++;
                continue;
            }
            trees[p.kind - 1]++;
            old += p.age > 1500;
            ages[i] |= p.age < 500 ? 1 : p.age < 1500 ? 2 : 4;
            if (p.height < 500)
                continue;
            canopy[i]++;
            if (report) {
                int x = p.x + p.dx, z = p.z + p.dz, r = p.radius;
                for (int j = max(0, (z - r) / 100); j <= min(3999, (z + r) / 100); j++)
                    for (int k = max(0, (x - r) / 100); k <= min(3999, (x + r) / 100); k++)
                        if (sq(j * 100 + 50 - z) + sq(k * 100 + 50 - x) <= sq(r) &&
                            !mask[k + j * 4000]++)
                            cover++;
            }
        }
        for (int i = 0; i < 25; i++) {
            auto &c = a.land[i];
            int herbs = 0;
            for (int n : {c.soil, c.humus, c.wood, c.water, c.wet, c.shade, c.roots, c.brush, c.top})
                if (unsigned(n) > 5000)
                    throw runtime_error("soil");
            stock += c.soil + c.humus + c.wood;
            for (int j = 0; j < 4; j++) {
                auto &v = c.bank[j];
                if (v.k && (v.k < 1 || v.k > 12 || v.f < 1 || v.f > N || v.g < -60 || v.g > 60))
                    throw runtime_error("seed");
                bank += v.k && v.end >= s.tick;
                int m = c.grass[j];
                if (unsigned(m) > 500)
                    throw runtime_error("grass");
                herbs += m;
                grass[j] += m;
                flowers += c.flowers >> j & 1;
            }
            if (unsigned(c.downstream) >= N || unsigned(c.incoming) > 150000000 ||
                unsigned(c.depth) > 1000)
                throw runtime_error("hydrology");
            for (auto &v : c.bank)
                if (v.tolerance < -60 || v.tolerance > 60)
                    throw runtime_error("seed trait");
            meadow += !canopy[i] && !under[i] && c.surface < 55 && herbs + c.steppe >= 5;
            scrub += !canopy[i] && under[i];
            mixed += ages[i] == 7;
            marsh += c.water > 880;
            if (unsigned(c.surface) > 1000000 || unsigned(c.capacity) > 1000000 ||
                unsigned(c.flood) > 96 || unsigned(c.catchment) > N ||
                unsigned(c.discharge) > 150000000)
                throw runtime_error("water state");
            if (unsigned(c.aquifer) > 1000000 || unsigned(c.width) > 3200 || unsigned(c.reeds) > 120 ||
                unsigned(c.steppe) > 100 || unsigned(c.aquatic) > 85 || unsigned(c.peak) > 150000000)
                throw runtime_error("wetland");
            stored += c.water + c.surface + c.incoming + c.aquifer;
            groundwater += c.aquifer;
            springs += c.spring > 0;
            cut += c.height < c.original;
            fill += c.height > c.original;
            balance += c.sediment;
            broad += c.width >= 800;
            reed += c.reeds;
            steppe += c.steppe;
            aquatic += c.aquatic;
            stock += c.reeds + c.steppe + c.aquatic;
            pools += c.surface;
            pending += c.incoming;
            lakes += c.capacity >= 200 && c.surface >= 200;
            channels += c.capacity < 200 && c.discharge >= 850;
            flooded += c.surface >= 55;
            riparian += c.flood > 12 && (canopy[i] || under[i]);
            stock += herbs;
            layers += canopy[i] && under[i] && herbs >= 5;
            multi += canopy[i] > 1;
        }
    }
    if (stored + s.evaporated + s.exported != s.initial + s.precipitation || s.erosion != s.deposited)
        throw runtime_error("water or sediment drift");
    if (balance)
        throw runtime_error("sediment drift");
    if (stock != s.stock)
        throw runtime_error("mass drift");
    if (!report)
        return;
    auto families = [](vector<int> &f) { return N + 1 - count(f.begin(), f.end(), 0); };
    auto effective = [](vector<int> &f) {
        double n = 0, q = 0;
        for (int v : f) {
            n += v;
            q += double(v) * v;
        }
        return n * n / max(1., q);
    };
    log << s.tick;
    for (int n : trees)
        log << ',' << n;
    for (int n : bush)
        log << ',' << n;
    for (int n : grass)
        log << ',' << n;
    log << ',' << young << ',' << layers << ',' << cover << ',' << flowers << ',' << bank << ',' << old
        << ',' << s.deaths << ',' << s.clones << ',' << s.shed << ',' << families(fam) << ','
        << families(clan) << ',' << multi << ',' << s.wind << ',' << s.pairs << ',' << s.sprouts << ','
        << effective(fam) << ',' << effective(clan) << ',' << meadow << ',' << scrub << ',' << mixed
        << ',' << marsh << ',' << s.losses << ',' << s.flow << ',' << lakes << ',' << channels << ','
        << flooded << ',' << riparian << ',' << stored << ',' << pools << ',' << pending << ','
        << s.precipitation << ',' << s.evaporated << ',' << s.exported << ',' << s.erosion << ','
        << s.initial << ',' << groundwater << ',' << springs << ',' << cut << ',' << fill << ','
        << s.revisions << ',' << s.rerouted << ',' << reed << ',' << steppe << ',' << aquatic << ','
        << broad << endl;
}
void readState(istream &in) {
    getbin(in, s);
    if (unsigned(s.drainage) > 1 || unsigned(s.disease) > 1 || unsigned(s.flow) > 1500000000 ||
        unsigned(s.losses) > 1000000000 || unsigned(s.dry) > 1 || unsigned(s.bank) > 1 ||
        unsigned(s.rare) > 1 || unsigned(s.cross) > 1 || unsigned(s.deaths) > 1000000000 ||
        unsigned(s.wind) > 1000000000 || unsigned(s.pairs) > 1000000000 ||
        unsigned(s.clones) > 1000000000 || unsigned(s.shed) > 1000000000 ||
        unsigned(s.sprouts) > 1000000000 || s.schema != 1701 || unsigned(s.tick) > 2000000 ||
        unsigned(s.births) > 1000000000)
        throw runtime_error("header");
    for (int b = 0; b < P; b++) {
        int n, id;
        getbin(in, id);
        getbin(in, n);
        if (id != b || unsigned(n) > 1024)
            throw runtime_error("tile");
        auto &a = blocks[b];
        getbin(in, a.land);
        a.plants.resize(n);
        for (auto &p : a.plants)
            getbin(in, p);
    }
    int end;
    getbin(in, end);
    if (end != -1)
        throw runtime_error("end");
    check(false);
}
void save(string path) {
    ofstream out(path, ios::binary);
    writeState(out);
}
// Optional bounded working set for offline advances. Soil and incoming seed banks
// stay resident. A parcel only reads neighbours for stem spacing, including diagonals.
void pagedAdvance(int n) {
    FILE *cache = nullptr;
#ifdef _WIN32
    tmpfile_s(&cache);
#else
    cache = tmpfile();
#endif
    if (!cache)
        throw runtime_error("parcel cache");
    int counts[P] = {};
    auto seek = [&](int i) {
        if (fseek(cache, long(i * 1024 * sizeof(Plant)), SEEK_SET))
            throw runtime_error("seek");
    };
    auto evict = [&](int i) {
        auto &v = blocks[i].plants;
        if (v.empty())
            return;
        if (v.size() > 1024)
            throw runtime_error("parcel capacity");
        seek(i);
        if (fwrite(v.data(), sizeof(Plant), v.size(), cache) != v.size())
            throw runtime_error("offload");
        counts[i] = int(v.size());
        vector<Plant>().swap(v);
    };
    auto load = [&](int i) {
        if (!counts[i])
            return;
        auto &v = blocks[i].plants;
        seek(i);
        v.resize(counts[i]);
        if (fread(v.data(), sizeof(Plant), v.size(), cache) != v.size())
            throw runtime_error("reload");
        counts[i] = 0;
    };
    for (int i = 0; i < P; i++)
        evict(i);
    while (n--) {
        bool active[P] = {};
        for (int i = s.tick % stride; i < P; i += stride)
            for (int z = max(0, i / 100 - 1); z <= min(99, i / 100 + 1); z++)
                for (int x = max(0, i % 100 - 1); x <= min(99, i % 100 + 1); x++)
                    active[x + 100 * z] = true;
        for (int i = 0; i < P; i++)
            if (active[i])
                load(i);
        step();
        for (int i = 0; i < P; i++)
            if (active[i])
                evict(i);
    }
    for (int i = 0; i < P; i++)
        load(i);
    fclose(cache);
}
int main(int argc, char **argv) try {
    if (argc == 2 && (string(argv[1]) == "serve" || string(argv[1]) == "live")) {
        ViewStats stats;
        bool live = string(argv[1]) == "live";
#ifdef _WIN32
        _setmode(_fileno(stdin), _O_BINARY);
        _setmode(_fileno(stdout), _O_BINARY);
#endif
        int n, loaded = 0;
        while (cin.read((char *)&n, 4)) {
            if (n < -1024)
                throw runtime_error("batch");
            if (n <= 0) {
                readState(cin);
                if (live)
                    stats.reset();
                loaded = 1;
                n = -n;
            }
            if (!loaded || n > 1024)
                throw runtime_error("batch");
            getbin(cin, s.dry);
            fill_n(dirty, P, false);
            int batch = n;
            while (n--)
                step(live ? &stats : nullptr);
            ostringstream out;
            writeState(out, true);
            if (live && batch > 0)
                stats.report(out);
            else
                check(true, out);
            auto bytes = out.str();
            put(cout, int(bytes.size()));
            cout << bytes << flush;
        }
        return 0;
    }
    if (argc != 6)
        throw runtime_error("mode seed/path output steps flag");
    string mode = argv[1], prefix = argv[3], flag = argv[5];
    int n = stoi(argv[4]);
    if (n < 0 || n > 1000000)
        throw runtime_error("steps");
    if (mode == "advance" || mode == "paged") {
        ifstream in(argv[2], ios::binary);
        readState(in);
        s.dry = flag == "dry";
    } else
        init(stoi(argv[2]), flag);
    if (mode != "series") {
        if (mode == "paged")
            pagedAdvance(n);
        else
            while (n--)
                step();
        check(false);
        save(prefix);
        return 0;
    }
    cout << "tick,t1,t2,t3,t4,t5,t6,b1,b2,b3,b4,b5,b6,dry,grass,tall,shade,young,layers,cover,flowers,"
            "bank,old,deaths,clones,shed,families,clans,multi,wind,pairs,sprouts,effectiveTrees,"
            "effectiveBush,meadow,scrub,mixed,marsh,losses,runoff,lakes,channels,flooded,riparian,"
            "stored,surface,pending,rain,evaporation,exported,erosion,initial,groundwater,springs,cut,"
            "fill,revisions,rerouted,reeds,steppe,aquatic,broad\n";
    vector<int> times;
    for (int i = 0; i <= n; i++) {
        bool shot = !i || i == n || i == 512 || i == 4096 || i == 10000 || i == 20000 || i == 32000 ||
                    i == 50000 || i == 75000 || i == 100000 || i == 250000 || i == 500000 ||
                    i == 750000 || i == 999536 || i == 990208 || i == 991744 || i == 994816 ||
                    i == 997888;
        if (shot || i % 10000 == 0) {
            check(true);
            if (shot)
                save(prefix + "-" + to_string(i) + ".bin");
        }
        if (i == n)
            break;
        auto start = chrono::steady_clock::now();
        step();
        times.push_back(int(
            chrono::duration_cast<chrono::nanoseconds>(chrono::steady_clock::now() - start).count()));
    }
    sort(times.begin(), times.end());
    if (n)
        cerr << "PASS steps " << n << " median/p99 ns " << times[n / 2] << " " << times[n * 99 / 100]
             << " stock " << s.stock << "\n";
    return 0;
} catch (exception &e) {
    cerr << e.what() << endl;
    return 1;
}
