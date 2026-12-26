# Карты PLANET-2

Готовые карты используются локально. Во время работы генератора запросов к внешним сервисам нет. Данные ниже распространяются с указанием авторства по [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Файлы проекта преобразованы из исходных данных. Организации-источники не участвуют в разработке симулятора.

## Климат

NASA POWER Project, NASA Langley Research Center, NASA Earth Science Division, Applied Sciences Program. Данные MERRA-2 предоставлены NASA Global Modeling and Assimilation Office. [Инструкции NASA POWER](https://power.larc.nasa.gov/docs/services/aws/), [метаданные исходного массива](https://nasa-power.s3.us-west-2.amazonaws.com/merra2/spatial/power_merra2_climatology_spatial_utc.zarr/.zmetadata), [лицензия источника](https://nasa-power.s3.us-west-2.amazonaws.com/LICENSE.txt).

В `earth_power_v1.bin` записана климатология UTC 2001–2020 из POWER 10.0.0. Сетка 576 × 361 с узлами от −180° до 179,375° через 0,625° и с юга на север от −90° до 90° через 0,5°. На узел приходится шесть целых int16 little-endian в сотых долях. Из годового слоя 13 взяты T2M (°C), RH2M (%), PRECTOTCORR (мм/сутки) и GWETROOT (доля насыщения корневого слоя). Последние два канала содержат минимум и максимум двенадцати среднемесячных T2M. Для отсутствующего GWETROOT записано −100. Это климатический реанализ, точность отдельной горной тропы он не описывает.

## Покрытие

© ESA WorldCover project 2020 / Contains modified Copernicus Sentinel data (2020) processed by ESA WorldCover consortium. Zanaga et al., [ESA WorldCover 10 m 2020 v100](https://doi.org/10.5281/zenodo.5571936). Использованы доли классов из [geodata](https://rspatial.github.io/geodata/reference/landcover.html), [исходные файлы UC Davis](https://geodata.ucdavis.edu/geodata/landuse/).

В `earth_cover_v1.bin` хранятся три доли по порядку — деревья, оголённая или слабо покрытая поверхность, постоянный снег и лёд. Средние из блоков 12 × 12 исходных пикселей по 30 угловых секунд округлены до процентов, пропуски исключены отдельно для каждого класса. Результат 3600 × 1440, с запада на восток от −180°, с севера на юг от 84° до −60°, шаг 0,1°. На пиксель три uint8, 255 означает пропуск, сжатие zlib. Остальные классы опущены, поэтому сумма может быть меньше 100%.

## Повторная сборка

Из корня проекта выполните в среде Python с requests, numpy, numcodecs и rasterio

```powershell
python tools/planetary/bake_climate.py
python tools/planetary/bake_cover.py
```

Проверено с Python 3.11, NumPy 2.0.2, numcodecs 0.16.6 и rasterio 1.4.4. При первой сборке загружается около 1 ГБ во временный каталог ОС. Скрипты выводят SHA-256 несжатых данных. Генератор сверяет их с константами в climate_fields.gd и land_cover.gd. При обновлении исходников перепроверьте единицы, период и контрольные точки до смены версии профиля.
