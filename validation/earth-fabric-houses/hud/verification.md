# Независимая проверка HUD Earth

**PASS** для HUD двух клиентов на `fedf2caa1bcb7b3a4d8adfce4591d5d3daa3fa77`, дерево `689c2537ec7561f9a3b61840f53bfdc835b43e91`. Сверены готовые результаты Windows, Godot 4.7.1 double, без повторного запуска. Трасса `pair.json` полностью совпала с исходной сессией `earth-pair-8c0475e724` (`python -u tools/earth_mvp.py --test-towers`). Девять попаданий, четыре совпадающие пары итоговых отчётов, ошибок в пяти журналах нет. Локальный тест счётчика завершился с нулём нарушений.

- При вводе `fps` игроком B его индикатор скрыт, у A оставался включённым. Сценарий проверил и обратное включение. При обрушении оба клиента показали 47 FPS, пик 150 мс. У сервера 58 FPS, пик 57 мс и 47 движущихся частей. После остановки клиенты и сервер показали 60 FPS, в покое 234 части. Это отдельные показания за окна от 0,5 с. Пик учитывает также предыдущее окно. Частота серверных кадров не измеряет число шагов физики.
- По формуле `replay.gd` независимо пересчитаны 456 интервалов на прямых участках `movement.csv`. Для отклонения шага от равномерного движения по X p95 исходной позиции равен 41,05 мм, расчёт сглаживания даёт 4,50 мм. В `live.csv` на аналогичных участках p95 уже равен 0,08 мм до отображения и 0,09 мм после. Обе записи около 60 FPS. Воспроизведение использует заданную скорость ±2,1 м/с и пустой отчёт о коррекциях. Выигрыш при рывках в записи не доказывает рост FPS или улучшение при любом сетевом режиме.

<details>
<summary>SHA-256 исходных файлов</summary>

```text
2db7d4f4a15fa9e0e0ae68c4f6378485bbfb02bdfbbb6b13bedf2c6fa59af478  artifacts/earth-fabric-houses/hudrelease.log
c971554ca7e1a33d0849f9f10a1a4b7ea3f7f7e57349394abf9b4578847ec600  artifacts/earth-fabric-houses/test_earth_frame_meter.txt
e903e8fa77e0493cbca98ea5f7eaa79bf42a1cf341b43795d2e21ae592e1d541  artifacts/earth-pair-8c0475e724/trial.json
dca701ce6bd7e3fd5e37c6b62da3c8e5537bdb77ae142657c4a97c7dd7d84f31  artifacts/earth-pair-8c0475e724/a/runtime.log
db33c8a3b35b56884c7201e57503a4ec1565c96e2a39485b5f3be672e624680a  artifacts/earth-pair-8c0475e724/b/runtime.log
12d7b3e324951da8c7f9a120256fa44786fae6f716066cf33f7c23d96cf1be0d  artifacts/earth-pair-8c0475e724/server/runtime.log
7e13b74061328cb38002de86c89b160a49fe4d3df65f763fc0d8c691893803c2  artifacts/earth-pair-8c0475e724/spatial/A-1.log
7e13b74061328cb38002de86c89b160a49fe4d3df65f763fc0d8c691893803c2  artifacts/earth-pair-8c0475e724/spatial/B-1.log
83f74c5f36b3fb088c0e6d0b8e91d3f5bb0327de2d99e662753b84fd545e25c3  validation/earth-fabric-houses/hud/pair.json
56011e32fe03eb19c04ec1807dabb24d6f74ed91cd6f039e315fa8973e6488c7  validation/earth-fabric-houses/hud/live.csv
a05e82ce4d51478a8687c3b79b797b2bddc880d93ce3c0c3198679f21b0d7a8f  validation/earth-fabric-houses/hud/movement.csv
60f85b23663bf922dd5cef43068b3c2e1e3bec8fae2f93dae2d82f85fb564cef  validation/earth-fabric-houses/hud/replay.gd
```

</details>
