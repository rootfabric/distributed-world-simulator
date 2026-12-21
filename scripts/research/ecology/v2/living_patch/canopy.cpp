// M12 research kernel. Little-endian signed 32-bit fields, centimetre positions.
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
constexpr int N = 4096, side = 64, size_cm = 25600, version = 1203;
constexpr int optimum[] = {270, 340, 510, 560, 730, 810};
constexpr int life[] = {270, 330, 215, 365, 250, 355};
constexpr int width_cm[] = {308, 375, 342, 330, 386, 365};
constexpr int tall_cm[] = {1750, 1320, 1610, 1830, 1420, 1590};
struct Ground {
    int wet, water, bed, down, soil, humus, wood, shade;
    int shrub, size, age, bx, bz, clone, brush, expires;
    int herb[4], years[4], flowers;
    int pioneer, px, pz, pTrait, pDepth, pUntil, sunBrush, sunUntil;
    int waiting, sx, sz, trait, depth, until;
};
struct Tree {
    int kind, x, z, gene, age, mass, height, radius, stress, generation, id, leanX, leanZ;
    int limbs[8];
};
struct State {
    int schema, seed, tick, births, deaths, clones, stock, drought, bare, control;
    Ground ground[N];
    Tree tree[N];
};
static_assert(sizeof(Ground) == 39 * 4 && sizeof(Tree) == 21 * 4 && sizeof(State) == (10 + 60 * N) * 4);
static State s;
using U = uint32_t;
U mix(U x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    return x ^ (x >> 16);
}
int sq(int x) { return x * x; }
int cell(int x, int z) { return x / 400 + 64 * (z / 400); }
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
        sum += int64_t(g.soil) + g.humus + g.wood + g.size;
        for (int h : g.herb)
            sum += h;
    }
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
    s.control = control;
    for (int i = 0; i < N; i++) {
        auto &g = s.ground[i];
        U h = mix(seed + U(i));
        double x = i % 64 * 4 + 2, z = i / 64 * 4 + 2;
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
        if (!bare && i % 64 < 2) {
            int k = 2 * clamp((g.wet - 185) / 220, 0, 2);
            g.waiting = k + 1 + h % 2;
            g.sx = int(x * 100 + h % 330 - 165);
            g.sz = int(z * 100 + (h / 331) % 330 - 165);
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
        for (int j : {i - 64, i + 64, i - 1, i + 1})
            if (j >= 0 && j < N && abs(i % 64 - j % 64) <= 1 && s.ground[j].bed < s.ground[g.down].bed)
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
    vector<uint8_t> mask(65536);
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
            for (int j = max(0, (z - r) / 100); j <= min(255, (z + r) / 100); j++)
                for (int i = max(0, (x - r) / 100); i <= min(255, (x + r) / 100); i++)
                    if (sq(i * 100 + 50 - x) + sq(j * 100 + 50 - z) <= sq(r))
                        mask[256 * j + i] = 1;
        }
    for (auto a : mask)
        m.cover += a;
    for (int i = 0; i < N; i++) {
        auto &g = s.ground[i];
        if (g.shrub)
            m.bush[g.shrub - 1]++;
        int sum = 0;
        for (int j = 0; j < 4; j++) {
            sum += g.herb[j];
            m.herbs[j] += g.herb[j];
            m.flowers += (g.flowers >> j) & 1;
        }
        m.layers += canopy[i] && g.size && sum >= 5;
    }
    return m;
}
void check(bool full) {
    if (s.schema != version || s.tick < 0 || s.tick > 10000000 || total() != s.stock || s.stock < 1)
        throw runtime_error("invalid snapshot or mass drift");
    if (!full)
        return;
    if (unsigned(s.births) > 100000000 || unsigned(s.deaths) > 100000000 ||
        unsigned(s.clones) > 100000000 || unsigned(s.drought) > 1 || unsigned(s.control) > 1 ||
        unsigned(s.bare) > 1)
        throw runtime_error("header");
    for (auto &g : s.ground) {
        if (unsigned(g.wet) > 1000 || unsigned(g.shade) > 1000 || unsigned(g.flowers) > 15 ||
            unsigned(g.age) > 1000 || g.trait < -65 || g.trait > 65 || g.pTrait < -65 || g.pTrait > 65 ||
            unsigned(g.depth) > 10000000 || unsigned(g.pDepth) > 10000000 || unsigned(g.down) >= N ||
            unsigned(g.shrub) > 6 || unsigned(g.brush) > 6 || unsigned(g.waiting) > 6 ||
            unsigned(g.pioneer) > 6 || unsigned(g.sunBrush) > 6 || !inside(g.px, g.pz) ||
            unsigned(g.soil) > 10000 || unsigned(g.humus) > 10000 || unsigned(g.wood) > 10000 ||
            unsigned(g.water) > 1000 || unsigned(g.size) > 80 || !inside(g.sx, g.sz) ||
            !inside(g.bx, g.bz) || (g.shrub == 0) != (g.size == 0))
            throw runtime_error("ground");
        for (int age : g.years)
            if (unsigned(age) > 1000)
                throw runtime_error("years");
        for (int h : g.herb)
            if (unsigned(h) > 100)
                throw runtime_error("herb");
    }
    for (auto &t : s.tree) {
        for (int a : t.limbs)
            if (unsigned(a) > 100)
                throw runtime_error("limb");
        if (unsigned(t.age) > 1000 || unsigned(t.generation) > 10000000 || unsigned(t.stress) > 1000 ||
            t.gene < -65 || t.gene > 65 || unsigned(t.kind) > 6 || !inside(t.x, t.z) ||
            unsigned(t.mass) > 180 || unsigned(t.radius) > 450 || unsigned(t.height) > 2100 ||
            (t.kind == 0) != (t.mass == 0) || t.leanX < -110 || t.leanX > 110 || t.leanZ < -110 ||
            t.leanZ > 110)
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
    for (int j = max(0, c / 64 - 1); j <= min(63, c / 64 + 1); j++)
        for (int i = max(0, c % 64 - 1); i <= min(63, c % 64 + 1); i++)
            for (int p = heads[64 * j + i]; p >= 0; p = linkNext[p]) {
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
    g.waiting = t.kind;
    g.sx = x;
    g.sz = z;
    g.trait = gene;
    g.depth = t.generation + 1;
    g.until = s.tick + (k % 2 ? 110 : 320);
}
int field(int i, int dx, int dz) {
    int u = i % 64 + dx, v = i / 64 + dz;
    return (unsigned(u) < 64 && unsigned(v) < 64) ? u + v * 64 : i;
}
void step() {
    U weather = mix(s.seed + U(s.tick) * 0x9e3779b9u);
    int phase = s.tick % 96;
    int rain = s.drought ? 0 : 8 + int(6 * sin(phase * 6.283185307 / 96));
    int windX = weather % 25600, windZ = mix(weather) % 25600;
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
        heightField[c] = max(heightField[c], t.height);
        if (t.mass < 16)
            continue;
        int r = t.radius + 150;
        int x = t.x + t.leanX, z = t.z + t.leanZ;
        for (int j = max(0, (z - r) / 400); j <= min(63, (z + r) / 400); j++)
            for (int i = max(0, (x - r) / 400); i <= min(63, (x + r) / 400); i++) {
                int d = sq(i * 400 + 200 - x) + sq(j * 400 + 200 - z);
                if (d < r * r) {
                    shadow[j * 64 + i] += min(800, t.radius * 3) * (r * r - d) / (r * r);
                    rootDemand[j * 64 + i] += t.mass / 50;
                }
            }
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
        bool blown = s.tick % 3 == 0 && t.height > 800 && sq(t.x - windX) + sq(t.z - windZ) < sq(1540) &&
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
        if ((t.age % 8) == 0) {
            // Persistent directional branch lengths. Opposing shade drives lateral growth.
            int dx = shadow[field(i, -1, 0)] - shadow[field(i, 1, 0)];
            int dz = shadow[field(i, 0, -1)] - shadow[field(i, 0, 1)];
            t.leanX = (3 * t.leanX + clamp(dx / 9, -100, 100)) / 4;
            t.leanZ = (3 * t.leanZ + clamp(dz / 9, -100, 100)) / 4;
            for (int j = 0; j < 8; j++) {
                constexpr int u[] = {1, 1, 0, -1, -1, -1, 0, 1}, v[] = {0, 1, 1, 1, 0, -1, -1, -1};
                int b = field(i, u[j], v[j]);
                int room = heightField[b] > t.height - 180 ? max(12, 100 - shadow[b] / 11) : 100;
                t.limbs[j] = clamp(t.limbs[j] + (poor || t.limbs[j] > room ? -5 : 9), 0, 100);
            }
        }
        if (t.mass >= 60 && t.age >= 34 && !poor && h % 3 == 0)
            disperse(t, h);
    }
    for (int i = 0; i < N; i++) {
        auto &g = s.ground[i];
        g.shade = min(940, shadow[i]);
        int runoff = max(0, g.water - 590) / 9;
        if (g.down != i) {
            flow[g.down] += runoff;
            flow[i] -= runoff;
        }
    }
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
        if (g.size) {
            int k = g.shrub - 1;
            ++g.age;
            if ((g.water < 35 && k >= 2) || (g.water > 930 && k < 4) || g.age > 125 + int(h % 40) ||
                (sun < (k % 2 ? 54 : 240) && h % 11 == 0) || (sun > 770 && k % 2 && h % 31 == 0)) {
                g.humus += g.size;
                g.size = g.shrub = 0;
            } else {
                if (g.size < 26 + 5 * (k % 3))
                    transfer(g.soil, g.size, 1);
                if (g.size >= 11 && h % 2 == 0) {
                    bool clone = !s.control && mix(h + 57) % 2 == 0;
                    int reach = clone ? 2 : 14;
                    int b = field(i, int(mix(h + 1) % (2 * reach + 1)) - reach,
                                  int(mix(h + 2) % (2 * reach + 1)) - reach);
                    auto &dest = s.ground[b];
                    if (b != i && abs(dest.wet - optimum[k]) < 152) {
                        if (clone && dest.water > 70 && dest.water < 910 && !dest.size &&
                            (k % 2 ? dest.shade > 285 : dest.shade < 695)) {
                            transfer(g.size, dest.size, 4);
                            dest.shrub = g.shrub;
                            dest.clone = g.clone;
                            dest.age = 0;
                            dest.bx = b % 64 * 400 + 40 + mix(h + 98) % 320;
                            dest.bz = b / 64 * 400 + 40 + mix(h + 99) % 320;
                            s.clones++;
                        } else {
                            if (k % 2 == 0) {
                                dest.sunBrush = k + 1;
                                dest.sunUntil = s.tick + 510;
                            } else {
                                dest.brush = k + 1;
                                dest.expires = s.tick + 380;
                            }
                        }
                    }
                }
            }
        }
        if (g.sunUntil < s.tick)
            g.sunBrush = 0;
        if (!g.size && g.sunBrush && sun > 325) {
            g.brush = g.sunBrush;
            g.expires = g.sunUntil;
            g.sunBrush = 0;
        }
        if (g.expires < s.tick)
            g.brush = 0;
        if (!g.size && g.brush && g.soil >= 3 && wet > 115 && wet < 930 &&
            (g.brush % 2 ? sun > 265 : sun < 400 || h % 41 == 0 || !s.tick)) {
            g.shrub = g.brush;
            g.brush = 0;
            g.age = 0;
            g.clone = 1 + int(h % 10000000);
            transfer(g.soil, g.size, 3);
            g.bx = i % 64 * 400 + 20 + mix(h + 31) % 360;
            g.bz = i / 64 * 400 + 20 + mix(h + 51) % 360;
        }
        if ((i + s.tick) % 4 == 0) {
            int l = max(20, sun - g.size * 7);
            int targets[] = {clamp((505 - wet) * l / 4650, 0, 64),
                             clamp((445 - abs(wet - 520)) * l / 6800, 0, 54),
                             clamp((wet - 555) * l / 4100, 0, 75),
                             clamp(max(0, wet - 240) * (640 - l) / 8700, 0, 35)};
            g.flowers = 0;
            for (int j = 0; j < 4; j++) {
                int &m = g.herb[j];
                int &age = g.years[j];
                if (m)
                    age += 4;
                if (age > 120 + int(mix(h + j) % 60) || !targets[j]) {
                    transfer(m, g.humus, 10);
                } else if (m < targets[j])
                    transfer(g.soil, m, min(6, targets[j] - m));
                else
                    transfer(m, g.humus, min(8, m - targets[j]));
                if (!m)
                    age = 0;
                if (m >= 9 && age >= 16 && (phase + 96 - 14 * j) % 96 < 21)
                    g.flowers |= 1 << j;
            }
        }
        if (g.pioneer && s.tick > g.pUntil)
            g.pioneer = 0;
        if (g.pioneer && sun - g.size * 3 > 310 && freeCount && g.soil >= 4 && available(g.px, g.pz)) {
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

void save(const string &path) {
    ofstream f(path, ios::binary);
    if (!f.write((const char *)&s, sizeof(s)))
        throw runtime_error("save");
}
void load(const string &path) {
    ifstream f(path, ios::binary);
    if (!f.read((char *)&s, sizeof(s)) || f.peek() != EOF)
        throw runtime_error("load");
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
         << ',' << m.old << ',' << s.deaths << ',' << s.clones << '\n';
}
// Synchronous request/response. EOF ends the worker even if the editor exits.
int serve() {
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
#endif
    ios::sync_with_stdio(false);
    cin.tie(nullptr);
    int steps;
    while (cin.read(reinterpret_cast<char *>(&steps), sizeof(steps))) {
        if (steps < 1 || steps > 1024 || !cin.read(reinterpret_cast<char *>(&s), sizeof(s)))
            throw runtime_error("request");
        check(true);
        for (int j=0; j<steps; ++j) {
            step();
            check(false);
        }
        check(true);
        if (!cout.write(reinterpret_cast<const char *>(&s), sizeof(s)).flush())
            return 1;
    }
    return 0;
}
int main(int argc, char **argv) try {
    if (argc==2 && string(argv[1])=="serve")
        return serve();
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
        init(stoi(argv[2]), flag == "bare", flag == "single");
    else
        throw runtime_error("unknown mode");
    vector<int> times;
    if (mode == "series")
        cout << "tick,t1,t2,t3,t4,t5,t6,b1,b2,b3,b4,b5,b6,dry,grass,tall,shade,young,layers,cover,"
                "flowers,depth,old,deaths,clones\n";
    for (int j = 0; j <= n; j++) {
        if (mode == "series" && (j == n || j % 500 == 0 || j == 40 || j == 80 || j == 120 || j == 180 ||
                                 j == 240 || j == 320 || j == 450 || j == 600)) {
            check(true);
            report();
            cout.flush();
            if (j <= 1000 || j == 2000 || j == 3000 || j == 5000 || j == 10000 || j == 25000 ||
                j == 50000 || j == 75000 || j == n)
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
             << " stock " << s.stock << " bytes " << sizeof(s) << "\n";
    }
    return 0;
} catch (const exception &ex) {
    cerr << ex.what() << "\n";
    return 1;
}
