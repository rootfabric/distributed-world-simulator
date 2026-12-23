"""Deterministic periodic regolith fields for the near terrain and rock shaders."""
from pathlib import Path

import numpy as np
from scipy.ndimage import gaussian_filter, zoom


def bake(seed, fine, n=1024):
    rng = np.random.default_rng(seed)

    def noise(step):
        # Periodic spline lattice, with both ends sampling the same neighbours.
        raw = rng.normal(size=(n // step, n // step))
        grid = zoom(raw, step, order=3, mode="grid-wrap", grid_mode=True) if step > 1 else raw
        return (grid - grid.mean()) / grid.std()

    # Heights in sample spacings. Slopes remain in metres/metre at any scale.
    density = np.clip(.46 + .28*noise(128) + .19*noise(32), .02, 1)
    h = np.zeros((n, n))
    for step, a in [(128, 1.45), (64, .94), (32, .64), (16, .39),
                    (8, .26), (4, .19), (2, .12), (1, .069)]:
        h += noise(step) * a
    tone = .51 + .042*noise(64) + .027*noise(16) + .026*noise(4)
    # Overlapping eroded depressions, raised rims and disrupted ejecta.
    for r, count in [(66, 5), (31, 19), (15, 85), (7, 430), (3.6, 1450)]:
        for _ in range(count):
            cx, cy = rng.integers(n, size=2)
            radius = r*rng.uniform(.57, 1.18)
            age, angle = rng.uniform(.02, .98), rng.uniform(0, 6.28)
            k = int(radius*2.1+2)
            y, x = np.mgrid[-k:k+1, -k:k+1]
            t = np.arctan2(y, x) + angle
            d = np.hypot(x, y)/radius
            d *= 1 + .05*np.sin(3*t) + .018*np.cos(9*t+angle) + .014*np.sin(16*t)
            rim = np.exp(-((d-1)/(.115+.24*age))**2)
            bowl = np.maximum(0, 1-d*d)**1.6
            apron = np.maximum(0, 1-np.abs(d-1.15)/.76)**2 * np.sin(19*t)**6
            index = ((cy+y) % n, (cx+x) % n)
            h[index] += min(radius, 45)*(.24-.17*age)*(-bowl+.245*rim+.11*apron)
            tone[index] += (.09*rim - .058*bowl + .11*apron)*(1-age)
            density[index] += (.20*rim + .32*apron)*(1-age)

    # Clustered chips with chipped polyhedral tops at sub-mesh scales.
    for r, count in [(9, 180), (4, 1800), (2, 8400), (1, 19500)]:
        c = rng.integers(0, n, (count, 2))
        cx, cy = c.T
        take = rng.random(count) < density[cy,cx]
        cx, cy = cx[take], cy[take]
        m = len(cx)
        angle = rng.random(m)*np.pi
        a, b = np.cos(angle), np.sin(angle)
        width = r * rng.uniform(.48, 1.22, m)
        length = width * rng.uniform(.54, 1.14, m)
        drift, tilt = rng.uniform(-.35, .35, (2, m))
        top = length * rng.uniform(.36, .92, m)
        reflectance = rng.uniform(-.19, .17, m)
        k = int(1.7*r+1)
        for y in range(-k, k+1):
            for x in range(-k, k+1):
                u = (a*x-b*y)/width
                v = (b*x+a*y)/length
                edge = np.maximum(np.maximum(abs(u), abs(v)), .74*abs(u+.94*v))
                shape = np.maximum(0., np.minimum(1. + u*drift + v*tilt, 2.2*(1.-edge)))
                ids = ((cy+y) % n, (cx+x) % n)
                h[ids] += top*shape
                tone[ids] += reflectance*shape - .16*np.exp(-((edge-1.)/.24)**2)

    dust = noise(1)
    tone += dust * (.096 if fine else .058)
    h += (.16 if fine else .086)*noise(1)*density
    h -= h.mean()
    smooth = gaussian_filter(h, .43, mode="wrap")
    for sigma, amount in [(1.45,.28),(5,.115),(13,.035)]:
        shelter = gaussian_filter(smooth, sigma, mode="wrap") - smooth
        tone -= np.clip(shelter*amount, -.028, .16)
    dx, dz = [(np.roll(smooth, -1, i)-np.roll(smooth, 1, i))*.5 for i in (1,0)]
    # RG: signed slopes, B: height (+/-16 samples), A: unsunlit albedo and cavity.
    data = np.stack([.5+dx*.48,.5+dz*.48,.5+smooth/32.,tone], axis=-1)
    return np.rint(data.clip(0.,1.)*255).astype("u1")


if __name__ == "__main__":
    out = Path(__file__).resolve().parents[3] / "assets/lunar_flight"
    for name, seed, fine in [("regolith",20260724,False),("grit",20260725,True)]:
        field = bake(seed, fine)
        field.tofile(out / (name+".bin"))
        print(name, field.shape, field.std(axis=(0,1)))
