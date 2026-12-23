# Карта Луны

moon.jpg — неизменённая [Moon 8K](https://www.solarsystemscope.com/textures/download/8k_moon.jpg)
от [Solar System Scope](https://www.solarsystemscope.com/textures/),
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
SHA-256 d1875bcec83588ca25e4802e576f6bb9f88b39e1e403cb41ff55867419c54796.
Используется для окраски диска. Высоты процедурные, без привязки к высотам LOLA.
relief.bin содержит периодическое поле высот в формате float16 LE, 1024 × 1024.
Генератор лежит в scripts/research/lunar_flight/bake_relief.py.

Карты Земли [Earth Day](https://www.solarsystemscope.com/textures/download/2k_earth_daymap.jpg)
и [Earth Clouds](https://www.solarsystemscope.com/textures/download/2k_earth_clouds.jpg)
получены без изменения от [Solar System Scope](https://www.solarsystemscope.com/textures/)
по [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
Слои объединены в шейдере неба.

regolith.bin и grit.bin содержат два процедурных периодических поля 1024 × 1024
в линейном RGBA8. RG задают уклоны, B высоту, A тон и локальное затенение.
Для пересборки служит scripts/research/lunar_flight/bake_regolith.py (NumPy, SciPy).
При запуске игры Python не требуется.

breccia.bin хранит процедурное поле сколов, угловатых включений и пор
512 × 512 в линейном RGBA8. RG задают уклоны, B профиль сколов, A тон.
Пересборка через scripts/research/lunar_flight/bake_breccia.py (NumPy, SciPy).
