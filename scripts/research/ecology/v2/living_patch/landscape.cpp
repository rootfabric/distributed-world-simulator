// M13 research kernel. Little-endian signed 32-bit fields, centimetre positions.
// The two pools share indices only for storage. Trees occupy continuous positions.
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
using namespace std;
constexpr int N = 16384, side = 128, size_cm = 51200, version = 1301;
constexpr int optimum[] = {270, 340, 510, 560, 730, 810};
constexpr int life[] = {270, 330, 215, 365, 250, 355};
constexpr int width_cm[] = {308, 375, 342, 330, 386, 365};
constexpr int tall_cm[] = {1750, 1320, 1610, 1830, 1420, 1590};
struct Ground {
    int wet, water, bed, down, soil, humus, wood, shade;
    int family, size, pFamily, bFamily, bTrait, sunFamily, brush, expires;
    int herb[4], years[4], flowers;
    int pioneer, px, pz, pTrait, pDepth, pUntil, sunBrush, sunUntil;
    int sunTrait, cachedRoots, cachedHeight, waiting, sx, sz, trait, depth, until;
};
struct Tree {
    int kind, x, z, gene, age, mass, height, radius, stress, generation, id, leanX, leanZ;
    int limbs[8], forks[8], family;
};
struct State {
    int schema, seed, tick, births, deaths, clones, stock, drought, bare, coarse, focus, shrubCount,
        brushBirths, shed;
    Ground ground[N];
    Tree tree[N];
};
static_assert(sizeof(Ground) == 42 * 4 && sizeof(Tree) == 30 * 4 && sizeof(State) == (14 + 72 * N) * 4);
static State s;

struct Bush {
    int kind, size, age, x, z, family, gene, id;
};
static vector<Bush> shrubs;
static vector<int> chains;
static int brushHead[N], biomass[N];
static bool nearCell[N], halo[N];
constexpr int tile(int i) { return (i % 128) / 16 + 8 * (i / 2048); }
void zones() {
    for (int i = 0; i < N; i++) {
        int x = i % 128, z = i / 128;
        int dx = abs(x / 16 - s.focus % 8), dz = abs(z / 16 - s.focus / 8);
        nearCell[i] = !s.coarse || max(dx, dz) <= 1;
        halo[i] =
            !s.coarse || (abs(x - s.focus % 8 * 16 - 8) <= 26 && abs(z - s.focus / 8 * 16 - 8) <= 26);
    }
}
int season() {
    int p = s.tick % 384;
    if (p < 64)
        return 30 + p;
    if (p < 224)
        return 94;
    if (p < 288)
        return 94 - (p - 224);
    return 30;
}

using U = uint32_t;
U mix(U x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    return x ^ (x >> 16);
}
int sq(int x) { return x * x; }
int cell(int x, int z) { return x / 400 + 128 * (z / 400); }
bool inside(int x, int z) { return unsigned(x) < size_cm && unsigned(z) < size_cm; }
int transfer(int &from, int &to, int amount) {
    int delta = min(from, amount);
    from -= delta;
    to += delta;
    return delta;
}
double elevation(double x, double z) {
    return 1.25 * sin(.061 * x + .029 * z) + .85 * cos(.079 * z) + .38 * sin(.14 * x - .13 * z);
}
int total() {
    int64_t sum = 0;
    for (auto &g : s.ground) {
        sum += int64_t(g.soil) + g.humus + g.wood;
        for (int h : g.herb)
            sum += h;
    }
    for (auto &b : shrubs)
        sum += b.size;
    for (auto &t : s.tree)
        sum += t.mass;
    if (sum < 0 || sum > 100000000)
        throw runtime_error("stock");
    return int(sum);
}
void init(int seed, bool bare, bool control) {
    s.schema = version;
    s.seed = seed;
    s.bare = bare;
    s.coarse = control;
    s.focus = 36;
    zones();
    for (int i = 0; i < N; i++) {
        auto &g = s.ground[i];
        U h = mix(seed + U(i));
        double x = i % 128 * 4 + 2, z = i / 128 * 4 + 2;
        g.bed = int(100 * elevation(x, z));
        g.wet = clamp(530 - g.bed +
                          int(229 * sin(.072 * x + .035 * z) + 175 * cos(.078 * z) +
                              101 * sin(.115 * x + .092 * z)) +
                          int(h % 85) - 42,
                      80, 950);
        g.water = g.wet / 2;
        g.soil = 265 + h % 100;
        g.humus = 40;
        g.herb[0] = 14;
        g.herb[1] = 25;
        g.herb[2] = 11;
        if (!bare && i % 128 < 2) {
            int k = 2 * clamp((g.wet - 185) / 220, 0, 2);
            g.waiting = k + 1 + h % 2;
            g.sx = int(x * 100 + h % 330 - 165);
            g.sz = int(z * 100 + (h / 331) % 330 - 165);
            g.family = i + 1;
            g.bFamily = i + 1;
            g.bTrait = int(h % 61) - 30;
            g.depth = 1;
            g.trait = int(h % 61) - 30;
            g.until = 240;
            g.brush = k + 1 + (h / 53) % 2;
            g.expires = 420;
        }
    }
    for (int i = 0; i < N; i++) {
        auto &g = s.ground[i];
        g.down = i;
        for (int j : {i - 128, i + 128, i - 1, i + 1})
            if (j >= 0 && j < N && abs(i % 128 - j % 128) <= 1 && s.ground[j].bed < s.ground[g.down].bed)
                g.down = j;
    }
    s.stock = total();
}
// Fine collision grid for recruitment, rebuilt in stable slot order.
// Coarser height and light fields are updated by splatting each live crown.
static int heads[N], linkNext[N], vacant[N], flow[N], heightField[N], shadow[N], rootDemand[N];
struct Metrics {
    int trees[6]{}, bush[6]{}, herbs[4]{}, young = 0, layers = 0, flowers = 0, cover = 0, depth = 0,
                                           old = 0;
};
Metrics metrics() {
    Metrics m;
    vector<uint8_t> mask(262144);
    bool canopy[N]{};
    for (auto &t : s.tree)
        if (t.kind) {
            if (t.mass < 16)
                m.young++;
            else
                m.trees[t.kind - 1]++;
            m.depth = max(m.depth, t.generation);
            m.old += t.age > 150;
            if (t.height < 500)
                continue;
            canopy[cell(t.x, t.z)] = true;
            int x = t.x + t.leanX, z = t.z + t.leanZ, r = t.radius;
            for (int j = max(0, (z - r) / 100); j <= min(511, (z + r) / 100); j++)
                for (int i = max(0, (x - r) / 100); i <= min(511, (x + r) / 100); i++)
                    if (sq(i * 100 + 50 - x) + sq(j * 100 + 50 - z) <= sq(r))
                        mask[512 * j + i] = 1;
        }
    for (auto a : mask)
        m.cover += a;
    for (int i = 0; i < N; i++) {
        auto &g = s.ground[i];

        int sum = 0;
        for (int j = 0; j < 4; j++) {
            sum += g.herb[j];
            m.herbs[j] += g.herb[j];
            m.flowers += (g.flowers >> j) & 1;
        }
        m.layers += canopy[i] && g.size && sum >= 5;
    }
    for (auto &b : shrubs)
        m.bush[b.kind - 1]++;
    return m;
}
void check(bool full) {
    if (s.schema != version || s.tick < 0 || s.tick > 1000000 || total() != s.stock || s.stock < 1)
        throw runtime_error("invalid snapshot or mass drift");
    if (!full)
        return;
    if (unsigned(s.births) > 1000000000 || unsigned(s.deaths) > 1000000000 ||
        unsigned(s.clones) > 1000000000 || unsigned(s.shed) > 1900000000 ||
        unsigned(s.brushBirths) > 1800000000 || unsigned(s.drought) > 1 || unsigned(s.coarse) > 1 ||
        unsigned(s.focus) >= 64 || unsigned(s.shrubCount) > 4 * N ||
        s.shrubCount != int(shrubs.size()) || unsigned(s.bare) > 1)
        throw runtime_error("header");
    for (auto &g : s.ground) {
        if (unsigned(g.family) > N || unsigned(g.pFamily) > N || unsigned(g.bFamily) > N ||
            unsigned(g.sunFamily) > N || unsigned(g.wet) > 1000 || unsigned(g.shade) > 1000 ||
            unsigned(g.flowers) > 15 || g.trait < -65 || g.trait > 65 || g.pTrait < -65 ||
            g.pTrait > 65 || unsigned(g.depth) > 10000000 || unsigned(g.pDepth) > 10000000 ||
            unsigned(g.down) >= N || unsigned(g.brush) > 6 || unsigned(g.waiting) > 6 ||
            unsigned(g.pioneer) > 6 || unsigned(g.sunBrush) > 6 || !inside(g.px, g.pz) ||
            unsigned(g.soil) > 10000 || unsigned(g.humus) > 10000 || unsigned(g.wood) > 10000 ||
            unsigned(g.water) > 1000 || unsigned(g.size) > 500 || !inside(g.sx, g.sz) ||
            unsigned(g.cachedRoots) > 1000 || unsigned(g.cachedHeight) > 2100 || g.bTrait < -60 ||
            g.bTrait > 60 || g.sunTrait < -60 || g.sunTrait > 60)
            throw runtime_error("ground");
        for (int age : g.years)
            if (unsigned(age) > 1000)
                throw runtime_error("years");
        for (int h : g.herb)
            if (unsigned(h) > 100)
                throw runtime_error("herb");
    }
    for (auto &b : shrubs)
        if (!inside(b.x, b.z) || b.kind < 1 || b.kind > 6 || b.size < 1 || b.size > 50 ||
            unsigned(b.family) > N || unsigned(b.age) > 500 || b.gene < -60 || b.gene > 60)
            throw runtime_error("shrub");
    for (auto &t : s.tree) {
        for (int a : t.limbs)
            if (unsigned(a) > 100)
                throw runtime_error("limb");
        if (unsigned(t.family) > N || unsigned(t.age) > 1000 || unsigned(t.generation) > 10000000 ||
            unsigned(t.stress) > 1000 || t.gene < -65 || t.gene > 65 || unsigned(t.kind) > 6 ||
            !inside(t.x, t.z) || unsigned(t.mass) > 180 || unsigned(t.radius) > 450 ||
            unsigned(t.height) > 2100 || (t.kind == 0) != (t.mass == 0) || t.leanX < -110 ||
            t.leanX > 110 || t.leanZ < -110 || t.leanZ > 110)
            throw runtime_error("stem");
    }
}
void indexTree(int p) {
    auto &t = s.tree[p];
    int i = cell(t.x, t.z);
    linkNext[p] = heads[i];
    heads[i] = p;
}
bool available(int x, int z) {
    int c = cell(x, z);
    for (int j = max(0, c / 128 - 1); j <= min(127, c / 128 + 1); j++)
        for (int i = max(0, c % 128 - 1); i <= min(127, c % 128 + 1); i++)
            for (int p = heads[128 * j + i]; p >= 0; p = linkNext[p]) {
                auto &t = s.tree[p];
                if (t.kind && sq(x - t.x) + sq(z - t.z) < sq(265))
                    return false;
            }
    return true;
}
void disperse(const Tree &t, U h) {
    int k = t.kind - 1;
    int reach = (k % 2) ? 2450 : 2900;
    int x = t.x + int(mix(h + 31) % (2 * reach)) - reach + 380;
    int z = t.z + int(mix(h + 72) % (2 * reach)) - reach;
    if (!inside(x, z))
        return;
    auto &g = s.ground[cell(x, z)];
    int gene = clamp(t.gene + int(mix(h + 813) % 15) - 7, -65, 65);
    int mismatch = abs(g.wet - optimum[k] - gene / 2);
    if (mismatch > 143)
        return;
    if (k % 2 == 0) {
        if (!g.pioneer ||
            mismatch < abs(g.wet - optimum[g.pioneer - 1] - g.pTrait / 2) + int(mix(h + 33) % 45)) {
            g.pFamily = t.family;
            g.pioneer = t.kind;
            g.px = x;
            g.pz = z;
            g.pTrait = gene;
            g.pDepth = t.generation + 1;
            g.pUntil = s.tick + 560;
        }
        return;
    }
    if (g.waiting && mix(h + 47) % 3 && mismatch >= abs(g.wet - optimum[g.waiting - 1] - g.trait / 2))
        return;
    g.family = t.family;
    g.waiting = t.kind;
    g.sx = x;
    g.sz = z;
    g.trait = gene;
    g.depth = t.generation + 1;
    g.until = s.tick + (k % 2 ? 110 : 320);
}
int field(int i, int dx, int dz) {
    int u = i % 128 + dx, v = i / 128 + dz;
    return (unsigned(u) < 128 && unsigned(v) < 128) ? u + v * 128 : i;
}

void addIndex(int p) {
    auto &b = shrubs[p];
    int i = cell(b.x, b.z);
    chains.push_back(brushHead[i]);
    brushHead[i] = p;
    biomass[i] += b.size;
}
bool plant(int x, int z, int kind, int family, int gene, int &source) {
    if (!inside(x, z) || source < 4)
        return false;
    int c = cell(x, z);
    for (int j = max(0, c / 128 - 1); j <= min(127, c / 128 + 1); ++j)
        for (int i = max(0, c % 128 - 1); i <= min(127, c % 128 + 1); ++i)
            for (int p = brushHead[i + j * 128]; p >= 0; p = chains[p]) {
                const auto &b = shrubs[p];
                if (sq(b.x - x) + sq(b.z - z) < sq(218 + (b.size / 2)))
                    return false;
            }
    source -= 4;
    int p = int(shrubs.size());
    shrubs.push_back({kind, 4, 0, x, z, family, gene, ++s.brushBirths});
    addIndex(p);
    return true;
}
void understory(U weather) {
    // Stable compaction, then recruitment. New shoots cannot reproduce during this pass.
    fill_n(brushHead, N, -1);
    fill_n(biomass, N, 0);
    chains.clear();
    int keep = 0;
    for (auto b : shrubs) {
        int i = cell(b.x, b.z), k = b.kind - 1;
        auto &g = s.ground[i];
        U h = mix(weather + b.id * 131u);
        int sun = 1000 - g.shade;
        ++b.age;
        bool poor = (g.water < 35 && k >= 2) || (g.water > 930 && k < 4) ||
                    (sun < (k % 2 ? 55 : 255) && h % 12 == 0) || (sun > 770 && k % 2 && h % 30 == 0);
        if (poor || b.age > 115 + b.gene / 4 + int(h % 48)) {
            g.humus += b.size;
            continue;
        }
        if (b.size < 27 + 5 * (k % 3) + b.gene / 8 && g.soil > 0)
            transfer(g.soil, b.size, 1);
        shrubs[keep] = b;
        addIndex(keep++);
    }
    shrubs.resize(keep);
    for (int p = 0; p < keep; p++) {
        const auto b = shrubs[p];
        int i = cell(b.x, b.z), k = b.kind - 1;
        U h = mix(weather + b.id * 31u);
        if (b.size < 12 || (nearCell[i] ? h % 4 != 0 : (s.tick + b.id) % 4 != 0))
            continue;
        bool clone = mix(h + 71) % 3 == 0;
        if (!clone && s.tick % 384 >= 320)
            continue;
        int range = clone ? 470 : 5800;
        int x = b.x + int(mix(h + 11) % (2 * range)) - range;
        int z = b.z + int(mix(h + 19) % (2 * range)) - range;
        if (!inside(x, z))
            continue;
        int dest = cell(x, z);
        auto &g = s.ground[dest];
        if (abs(g.wet - optimum[k] - b.gene / 3) > 170)
            continue;
        if (clone) {
            if (g.water > 65 && g.water < 915 && (k % 2 ? g.shade > 260 : g.shade < 700) &&
                plant(x, z, b.kind, b.family, b.gene, shrubs[p].size)) {
                biomass[i] -= 4;
                s.clones++;
            }
        } else {
            int trait = clamp(b.gene + int(mix(h + 29) % 11) - 5, -60, 60);
            if (k % 2) {
                g.brush = b.kind;
                g.expires = s.tick + 410;
                g.bFamily = b.family;
                g.bTrait = trait;
            } else {
                g.sunBrush = b.kind;
                g.sunUntil = s.tick + 530;
                g.sunFamily = b.family;
                g.sunTrait = trait;
            }
        }
    }
    for (int i = 0; i < N; ++i) {
        auto &g = s.ground[i];
        if (!g.brush && !g.sunBrush)
            continue;
        if (!nearCell[i] && s.tick && (i + s.tick) % 4)
            continue;
        int sun = 1000 - g.shade, wet = (g.wet * 2 + g.water) / 3;
        if (g.sunUntil < s.tick)
            g.sunBrush = 0;
        if (g.expires < s.tick)
            g.brush = 0;
        U h = mix(weather + i * 47u);
        bool bright = g.sunBrush && sun > 325;
        int kind = bright ? g.sunBrush : g.brush;
        if (!kind || wet <= 115 || wet >= 930 ||
            (kind % 2 ? sun <= 265 : (sun >= 420 && h % 41 && s.tick)))
            continue;
        if (plant(i % 128 * 400 + int(h % 400), i / 128 * 400 + int(mix(h + 5) % 400), kind,
                  bright ? g.sunFamily : g.bFamily, bright ? g.sunTrait : g.bTrait, g.soil)) {
            if (bright)
                g.sunBrush = 0;
            else
                g.brush = 0;
        }
    }
    s.shrubCount = int(shrubs.size());
    for (int i = 0; i < N; i++)
        s.ground[i].size = biomass[i];
}

void step() {
    bool full = !s.coarse || s.tick % 4 == 0;
    int leaf = season();
    U weather = mix(s.seed + U(s.tick) * 0x9e3779b9u);
    int phase = s.tick % 384;
    int rain = s.drought ? 0 : 8 + int(6 * sin(phase * 6.283185307 / 384));
    int windX = weather % 51200, windZ = mix(weather) % 51200;
    fill_n(heads, N, -1);
    fill_n(shadow, N, 0);
    fill_n(heightField, N, 0);
    fill_n(rootDemand, N, 0);
    fill_n(flow, N, 0);
    int freeCount = 0;
    for (int p = 0; p < N; p++) {
        auto &t = s.tree[p];
        if (!t.kind) {
            vacant[freeCount++] = p;
            continue;
        }
        indexTree(p);
        int c = cell(t.x, t.z);
        if (!full && !halo[c])
            continue;
        heightField[c] = max(heightField[c], t.height);
        if (t.mass < 16)
            continue;
        int r = t.radius + 150;
        int x = t.x + t.leanX, z = t.z + t.leanZ;
        for (int j = max(0, (z - r) / 400); j <= min(127, (z + r) / 400); j++)
            for (int i = max(0, (x - r) / 400); i <= min(127, (x + r) / 400); i++) {
                int d = sq(i * 400 + 200 - x) + sq(j * 400 + 200 - z);
                if (d < r * r) {
                    shadow[j * 128 + i] += min(800, t.radius * 3) * (r * r - d) / (r * r) *
                                           (t.kind == 1 || t.kind == 4 ? 100 : 65 + leaf / 3) / 100;
                    rootDemand[j * 128 + i] += t.mass / 50;
                }
            }
    }
    // 64 tiles exchange seeds and runoff every step. Refresh remote light/root fields every fourth step.
    for (int j = 0; j < N; j++) {
        auto &g = s.ground[j];
        if (full || nearCell[j]) {
            g.shade = min(940, shadow[j]);
            g.cachedRoots = rootDemand[j];
            g.cachedHeight = heightField[j];
        } else {
            rootDemand[j] = g.cachedRoots;
            heightField[j] = g.cachedHeight;
        }
        shadow[j] = g.shade;
    }
    for (int p = 0; p < N; p++) {
        auto &t = s.tree[p];
        if (!t.kind)
            continue;
        int i = cell(t.x, t.z), k = t.kind - 1;
        auto &g = s.ground[i];
        U h = mix(weather + p * 337u);
        int light = heightField[i] > t.height + 130 ? max(45, 1000 - shadow[i]) : 1000;
        if (t.mass < 16)
            light = max(30, 1000 - shadow[i] - g.size * 3);
        int wet = (g.wet * 2 + g.water) / 3;
        bool poor = wet < 100 || light < (k % 2 ? 80 : 155) || !g.soil;
        t.stress = max(0, t.stress + (poor ? 1 : -1));
        ++t.age;
        if (phase >= 224 && phase < 288 && k != 0 && k != 3 && t.mass > 35 && h % 16 == 0)
            transfer(t.mass, g.humus, 1);
        bool blown =
            s.tick % 3 == 0 && t.height > 800 &&
            int64_t(t.x - windX) * (t.x - windX) + int64_t(t.z - windZ) * (t.z - windZ) < sq(1540) &&
            h % 100 < 42;
        if (blown || t.stress > 22 || t.age > life[k] + t.gene) {
            g.wood += t.mass;
            t = Tree{};
            s.deaths++;
            continue;
        }
        if (!poor && t.mass < 180) {
            int gain = 1 + int(h % 3);
            transfer(g.soil, t.mass, min(gain, 180 - t.mass));
        }
        t.height = t.mass * (tall_cm[k] + t.gene) / 180;
        t.radius = t.mass * (width_cm[k] - t.gene / 2) / 180;
        if (t.age % 8 == 0 && (nearCell[i] || t.age % 16 == 0)) {
            // Persistent directional branch lengths. Opposing shade drives lateral growth.
            int dx = shadow[field(i, -1, 0)] - shadow[field(i, 1, 0)];
            int dz = shadow[field(i, 0, -1)] - shadow[field(i, 0, 1)];
            t.leanX = (3 * t.leanX + clamp(dx / 9, -100, 100)) / 4;
            t.leanZ = (3 * t.leanZ + clamp(dz / 9, -100, 100)) / 4;
            for (int j = 0; j < 8; j++) {
                constexpr int u[] = {1, 1, 0, -1, -1, -1, 0, 1}, v[] = {0, 1, 1, 1, 0, -1, -1, -1};
                int b = field(i, u[j], v[j]);
                int room = heightField[b] > t.height - 180 ? max(12, 100 - shadow[b] / 11) : 100;
                int stride = nearCell[i] ? 1 : 2;
                t.limbs[j] = clamp(t.limbs[j] + stride * (poor || t.limbs[j] > room ? -5 : 9), 0, 100);
                int pair = 0;
                for (int side = 0; side < 2; side++) {
                    int old = (t.forks[j] >> (side * 8)) & 255;
                    int branch = (j + (side ? 1 : 7)) % 8;
                    int local = shadow[field(i, u[branch], v[branch])];
                    bool occluded =
                        poor || t.limbs[j] < 25 || (local > 865 && heightField[b] > t.height);
                    int length = clamp(old + stride * (occluded ? -18 : 8 + t.gene / 22), 0, 100);
                    if (old && !length) {
                        ++s.shed;
                        transfer(t.mass, g.humus, min(1, max(0, t.mass - 16)));
                    }
                    pair |= length << (side * 8);
                }
                t.forks[j] = pair;
            }
        }
        if (t.mass >= 60 && t.age >= 34 && !poor && s.tick % 384 >= 64 && s.tick % 384 < 320 &&
            h % 2 == 0)
            disperse(t, h);
    }
    for (int i = 0; i < N; i++) {
        auto &g = s.ground[i];

        int runoff = max(0, g.water - 590) / 9;
        if (g.down != i) {
            flow[g.down] += runoff;
            flow[i] -= runoff;
        }
    }
    understory(weather);
    for (int i = 0; i < N; i++) {
        auto &g = s.ground[i];
        U h = mix(weather + U(i) * 571 + 7019);
        g.water = clamp(g.water + flow[i] + rain + (g.wet - g.water) / 24 - 9 + g.shade / 150 -
                            rootDemand[i] - g.size / 20,
                        0, 1000);
        int wet = (g.wet * 2 + g.water) / 3, sun = 1000 - g.shade;
        if (g.wood && (i + s.tick) % 3 == 0 && wet > 120)
            transfer(g.wood, g.humus, 1 + g.wood / 80);
        if (wet > 105)
            transfer(g.humus, g.soil, 1 + g.humus / 14);
        int stride = nearCell[i] ? 1 : 2;
        if ((i + s.tick) % (4 * stride) == 0) {
            int l = max(20, sun - g.size * 7);
            int targets[] = {clamp((505 - wet) * l / 4650, 0, 128),
                             clamp((445 - abs(wet - 520)) * l / 6800, 0, 54),
                             clamp((wet - 555) * l / 4100, 0, 75),
                             clamp(max(0, wet - 240) * (640 - l) / 8700, 0, 35)};
            g.flowers = 0;
            for (int j = 0; j < 4; j++) {
                int &m = g.herb[j];
                int &age = g.years[j];
                if (m)
                    age += 4 * stride;
                if (age > 120 + int(mix(h + j) % 60) || !targets[j]) {
                    transfer(m, g.humus, 10 * stride);
                } else if (m < targets[j])
                    transfer(g.soil, m, min(6 * stride, targets[j] - m));
                else
                    transfer(m, g.humus, min(8 * stride, m - targets[j]));
                if (!m)
                    age = 0;
                if (m >= 9 && age >= 16 && (phase + 384 - 38 * j) % 384 < 75)
                    g.flowers |= 1 << j;
            }
        }
        if (g.pioneer && s.tick > g.pUntil)
            g.pioneer = 0;
        if (g.pioneer && sun - g.size * 3 > 310 && freeCount && g.soil >= 4 && available(g.px, g.pz)) {
            g.family = g.pFamily;
            g.waiting = g.pioneer;
            g.sx = g.px;
            g.sz = g.pz;
            g.trait = g.pTrait;
            g.depth = g.pDepth;
            g.until = g.pUntil;
            g.pioneer = 0;
        }
        if (g.waiting && s.tick > g.until)
            g.waiting = 0;
        if (g.waiting && freeCount && g.soil >= 4 && g.wet > 128 && g.wet < 944 && wet > 120 &&
            abs(g.wet - optimum[g.waiting - 1] - g.trait) < 200 &&
            sun - g.size * 3 > (g.waiting % 2 ? 310 : 90) &&
            (g.waiting % 2 || sun < 680 || h % 37 == 0 || !s.tick) && available(g.sx, g.sz)) {
            int p = vacant[--freeCount];
            auto &t = s.tree[p];
            t.family = g.family;
            t.kind = g.waiting;
            t.x = g.sx;
            t.z = g.sz;
            t.gene = g.trait;
            t.generation = g.depth;
            t.id = ++s.births;
            transfer(g.soil, t.mass, 4);
            g.waiting = 0;
            indexTree(p);
        }
    }
    ++s.tick;
}

void writeState(ostream &out) {
    out.write(reinterpret_cast<const char *>(&s), sizeof(s));
    if (!shrubs.empty())
        out.write(reinterpret_cast<const char *>(shrubs.data()), shrubs.size() * sizeof(Bush));
    if (!out)
        throw runtime_error("write");
}
void readState(istream &in) {
    if (!in.read(reinterpret_cast<char *>(&s), sizeof(s)) || unsigned(s.shrubCount) > 4 * N)
        throw runtime_error("header");
    shrubs.resize(s.shrubCount);
    if (!shrubs.empty() &&
        !in.read(reinterpret_cast<char *>(shrubs.data()), shrubs.size() * sizeof(Bush)))
        throw runtime_error("payload");
    check(true);
    zones();
}
void save(const string &path) {
    ofstream f(path, ios::binary);
    writeState(f);
}
void load(const string &path) {
    ifstream f(path, ios::binary);
    readState(f);
    if (f.peek() != EOF)
        throw runtime_error("size");
    check(true);
}
void report() {
    auto m = metrics();
    cout << s.tick;
    for (int a : m.trees)
        cout << ',' << a;
    for (int a : m.bush)
        cout << ',' << a;
    for (int a : m.herbs)
        cout << ',' << a;
    cout << ',' << m.young << ',' << m.layers << ',' << m.cover << ',' << m.flowers << ',' << m.depth
         << ',' << m.old << ',' << s.deaths << ',' << s.clones;
    vector<int> families(N + 1), clans(N + 1), density(N);
    int multi = 0, peaks = 0, open = 0, edge = 0, fruit = 0;
    for (auto &t : s.tree)
        if (t.kind) {
            families.at(t.family) = 1;
            fruit += t.age >= 34 && t.mass >= 60 && s.tick % 384 >= 64 && s.tick % 384 < 320;
        }
    for (auto &b : shrubs) {
        clans.at(b.family) = 1;
        peaks = max(peaks, ++density[cell(b.x, b.z)]);
    }
    for (int i = 0; i < N; i++) {
        multi += density[i] > 1;
        if (s.ground[i].shade < 200) {
            open++;
            edge += s.ground[field(i, 1, 0)].shade > 560 || s.ground[field(i, -1, 0)].shade > 560 ||
                    s.ground[field(i, 0, 1)].shade > 560 || s.ground[field(i, 0, -1)].shade > 560;
        }
    }
    cout << ',' << s.shed << ',' << count(families.begin(), families.end(), 1) << ','
         << count(clans.begin(), clans.end(), 1) << ',' << multi << ',' << peaks << ',' << open << ','
         << edge << ',' << fruit << '\n';
}
int main(int argc, char **argv) try {
    if (argc == 2 && string(argv[1]) == "serve") {
#ifdef _WIN32
        _setmode(_fileno(stdin), _O_BINARY);
        _setmode(_fileno(stdout), _O_BINARY);
#endif
        ios::sync_with_stdio(false);
        cin.tie(nullptr);
        int steps;
        while (cin.read((char *)&steps, 4)) {
            if (steps <= 0 || steps > 1024)
                throw runtime_error("request");
            readState(cin);
            for (int j = 0; j < steps; j++) {
                step();
                check(false);
            }
            check(true);
            writeState(cout);
            cout.flush();
        }
        return 0;
    }
    if (argc != 6)
        throw runtime_error("mode input output count flag");
    string mode = argv[1], path = argv[3], flag = argv[5];
    int n = stoi(argv[4]);
    if (n < 0 || n > 1000000)
        throw runtime_error("steps");
    if (mode == "advance") {
        load(argv[2]);
        s.drought = flag == "dry";
    } else if (mode == "init" || mode == "series")
        init(stoi(argv[2]), flag == "bare", flag == "adaptive");
    else
        throw runtime_error("unknown mode");
    vector<int> times;
    if (mode == "series")
        cout << "tick,t1,t2,t3,t4,t5,t6,b1,b2,b3,b4,b5,b6,dry,grass,tall,shade,young,layers,cover,"
                "flowers,depth,old,deaths,clones,shed,families,clans,multi,peak,open,edge,fruit\n";
    for (int j = 0; j <= n; j++) {
        if (mode == "series" &&
            (j == n || j == 99536 || j == 99616 || j == 99712 || j == 99792 || j % 500 == 0 || j == 40 ||
             j == 80 || j == 120 || j == 180 || j == 240 || j == 320 || j == 450 || j == 600)) {
            check(true);
            report();
            cout.flush();
            if (j == 99536 || j == 99616 || j == 99712 || j == 99792 || j <= 1000 || j == 2000 ||
                j == 3000 || j == 5000 || j == 10000 || j == 25000 || j == 50000 || j == 75000 || j == n)
                save(path + "-" + to_string(j) + ".bin");
        }
        if (j == n)
            break;
        auto start = chrono::steady_clock::now();
        step();
        times.push_back(int(
            chrono::duration_cast<chrono::nanoseconds>(chrono::steady_clock::now() - start).count()));
        check(false);
    }
    check(true);
    if (mode != "series")
        save(path);
    if (mode == "series" && n) {
        sort(times.begin(), times.end());
        cerr << "PASS steps " << n << " median/p99 ns " << times[n / 2] << " " << times[n * 99 / 100]
             << " stock " << s.stock << " bytes " << (sizeof(s) + sizeof(Bush) * shrubs.size()) << "\n";
    }
    return 0;
} catch (const exception &ex) {
    cerr << ex.what() << "\n";
    return 1;
}
