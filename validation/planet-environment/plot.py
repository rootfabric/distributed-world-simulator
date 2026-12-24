"""Plot the Godot samples from sample.gd. Run from the repository root."""
import matplotlib
matplotlib.use("Agg")
from matplotlib import pyplot as plt
from matplotlib.colors import LinearSegmentedColormap
import numpy as np

data = np.loadtxt("artifacts/temperatures.csv", delimiter=",", skiprows=1).reshape(180, 360, 5)
ink = "#112f44"
muted = "#3e6071"
fig = plt.figure(figsize=(14, 7.4), facecolor="#f5f8f8")
fig.text(.053, .91, "Температура на Земле и Луне", fontsize=26, weight="bold", color=ink)
fig.text(.054, .852, "Начало игровой сессии   /   Шаг сетки 1°   /   У каждого тела своя шкала, °C",
         fontsize=13, color=muted)
panels = [
    (.055, "Земля", "Воздух у поверхности", 3, [-60, -40, -20, 0, 20, 40],
     "Широта и высота задают среднюю температуру.\nДнём воздух теплеет, ночью остывает.\nВо влажном воздухе при морозе выпадает снег."),
    (.55, "Луна", "Поверхность грунта", 4, [-170, -100, 0, 60, 120],
     "Освещённый грунт нагревается до +120 °C.\nВ тени температура опускается до −170 °C.\nНа Луне нет осадков и растительности."),
]
for left, name, label, channel, ticks, text in panels:
    fig.text(left, .765, name, color=ink, fontsize=19, weight="bold")
    fig.text(left + .098, .767, label, color=muted, fontsize=13)
    ax = fig.add_axes([left, .345, .4, .378])
    zero = -ticks[0] / (ticks[-1] - ticks[0])
    colors = [(0, "#1e3166"), (.54 * zero, "#328fbc"), (zero, "#dbf3ed"),
              (zero + .36*(1-zero), "#f4da80"), (zero+.7*(1-zero), "#f58044"), (1, "#b32b45")]
    cmap = LinearSegmentedColormap.from_list("temperature", colors)
    image = ax.imshow(data[:, :, channel], extent=(-180, 180, -90, 90), origin="upper",
                      interpolation="nearest", cmap=cmap, vmin=ticks[0], vmax=ticks[-1])
    ax.set_xticks([-180, -90, 0, 90, 180], ["180°", "90° З", "0°", "90° В", "180°"])
    ax.set_yticks([-90, -45, 0, 45, 90], ["90° Ю", "45°", "0°", "45°", "90° С"])
    ax.tick_params(length=0, colors=muted, labelsize=10, pad=6)
    ax.grid(color="white", linewidth=.8, alpha=.40)
    ax.axhline(0, color="white", linewidth=1.15, linestyle="--")
    ax.spines[:].set_visible(False)
    cb = fig.colorbar(image, cax=fig.add_axes([left, .264, .4, .021]), orientation="horizontal", ticks=ticks)
    cb.ax.tick_params(length=0, colors=ink, labelsize=10, pad=5)
    cb.outline.set_visible(False)
    fig.text(left, .064, text, fontsize=12, linespacing=1.46, color=ink)
fig.savefig("validation/planet-environment/temperature.png", dpi=120)
