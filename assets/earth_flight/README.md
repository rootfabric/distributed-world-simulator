# Данные Earth Flight

Данные поставляются локально. Сеть для полёта не требуется.

* [Solar System Scope](https://www.solarsystemscope.com/textures/), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
  Исходные JPEG без изменения файлов. Карты [дня](https://www.solarsystemscope.com/textures/download/8k_earth_daymap.jpg),
  [ночи](https://www.solarsystemscope.com/textures/download/8k_earth_nightmap.jpg) и
  [облачности](https://www.solarsystemscope.com/textures/download/8k_earth_clouds.jpg) смешиваются в шейдере.
* [Poly Haven](https://polyhaven.com/license), CC0. Использованы исходные карты diffuse 1K JPEG
  [Grass Path 2](https://polyhaven.com/a/grass_path_2), [Rock Face 03](https://polyhaven.com/a/rock_face_03),
  [Aerial Grass Rock](https://polyhaven.com/a/aerial_grass_rock), [Rocky Terrain 02](https://polyhaven.com/a/rocky_terrain_02).
* earth.bin — [GMT IGPP Earth Relief](https://www.generic-mapping-tools.org/remote-datasets/earth-relief.html),
  [Tozer et al., 2019, SRTM15+](https://doi.org/10.1029/2019EA000658).
  [18 блоков earth_relief_02m_p](https://oceania.generic-mapping-tools.org/server/earth/earth_relief/earth_relief_02m_p/)
  приведены к растру 8192 × 4096, значения в метрах, север вверху.
* alps.bin — [Terrain Tiles, Mapzen](https://registry.opendata.aws/terrain-tiles/), получено 21.12.2026,
  [атрибуция](https://github.com/tilezen/joerd/blob/master/docs/attribution.md).
  Europe terrain data produced using Copernicus data and information funded by the European Union - EU-DEM layers.
  Дополнительно NASA SRTM, USGS, NOAA ETOPO1.
  Перепроецированный фрагмент 49 × 49 км, 1024 × 1024. Входные файлы
  https://s3.amazonaws.com/elevation-tiles-prod/terrarium/11/{x}/{y}.png
  при x от 1067 до 1070, y от 722 до 725, сохраняются как {x}_{y}.png.
* detail.bin — периодический шум 512 × 512. Малые формы и растительность процедурные.

Для воспроизведения положить указанные jp2 и png в artifacts/runtime/earth-flight/
и запустить scripts/research/earth_flight/bake.py с NumPy, Pillow и SciPy.
Все три поля хранятся как little-endian float16 со сжатием zlib.

Поле высот трещиноватой породы `joints.bin` хранится в том же формате.
Его воспроизводит `python tools/earth_joint_field.py` с NumPy без внешних данных.
