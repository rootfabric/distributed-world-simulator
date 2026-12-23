# Независимая сверка L1–L7

**PASS** для сценариев на `89f5a0ae7e3936b262b9f7910f8f4043bc18d7af`, дерево `fda61dfaf05bc4a855a659d01203e4127275daa8`. Публикация 08101d0e оставила игровой код и тесты неизменными. Повторных запусков не проводилось.

- В трёх исходных `trial.json` совпал SHA, в пяти журналах каждой сессии нет ошибок. После девяти попаданий четыре пары отчётов A и B совпали при пустых очередях графики. Каменный завал изменился с 74 до 85 осевших фрагментов. У бетона их 48, у стали 59 и 40 изгибов. Подтверждены три режима сброса, по 20 переходов и одинаковая контрольная сумма предметов. Все четыре локальных лога совпадают с опубликованными после нормализации концов строк. Тест потока подтвердил 116 символов для изменения позы и 4360 для полного снимка.
- Для трёх инструментированных прогонов совпали 33 контрольные суммы. По CSV для всех 36 окон сверены число кадров, первый интервал, максимум и p95 по индексу `floor(0.95 × (n − 1))`. В паре до и после сумма длин полей уменьшилась с 10 045 096 до 1 033 860 символов. Сумма времени подготовки и отправки снизилась с 2635,289 до 960,667 мс. Выигрыш на первом кадре клиента подтверждён. Время серверного кадра при обрушении остаётся нестабильным. Замеры с таймерами характеризуют локальный опыт, без гарантии 60 Гц.

<details>
<summary>Исходные журналы проверок без таймеров, SHA-256 от байтов в artifacts/</summary>

Windows, Godot 4.7.1 double. Команды указаны в [отчёте](README.md), коды выхода 0 по данным исполнителя.

```text
4815861e2421b822d1458e584eb90445082e2ce5ed576ee69311c7518e756a87  earth-fabric-houses/finaltowers.log
0de312a0017cd87809a548921e908ea81c3bdb85bb36d2037170066f23f6f063  earth-pair-1a6565b76a/trial.json
6a92260d757b5e9baf8efc93f07397f8d354b31727ef0560c8715c1ef493f8e2  earth-pair-1a6565b76a/a/runtime.log
d2309dbe60fd2564f1b7cd1b66154c75b7059547dbf05928c5a42871a590dc14  earth-pair-1a6565b76a/b/runtime.log
5ef64b5bb847f6d4a6794482ae1a881e38b389ba905af79dd04713bbcdc5fec6  earth-pair-1a6565b76a/server/runtime.log
7e13b74061328cb38002de86c89b160a49fe4d3df65f763fc0d8c691893803c2  earth-pair-1a6565b76a/spatial/A-1.log
7e13b74061328cb38002de86c89b160a49fe4d3df65f763fc0d8c691893803c2  earth-pair-1a6565b76a/spatial/B-1.log
40e57bbf8eb22dd2863d22dddd1c94673772fe92719546f482c85e17e4936723  earth-fabric-houses/finalreset.log
879d6927ac244034b12a32159af2453f2bf275ebd29e7969f842b08d6e602797  earth-pair-aa0e5689f6/trial.json
8cd9a80e64aacb8b34bd60e4b49e011b35f1c4316130f841f42ced56a335ef1e  earth-pair-aa0e5689f6/a/runtime.log
49799e4633bc462ca0b6fd98e233b3b0e4ce9294c85102cb2c3b44999bcfe2f9  earth-pair-aa0e5689f6/b/runtime.log
47bdcb1ce29bde5274c2123f819efa3eebbf66f44d4b2712313754496b002c5a  earth-pair-aa0e5689f6/server/runtime.log
7e13b74061328cb38002de86c89b160a49fe4d3df65f763fc0d8c691893803c2  earth-pair-aa0e5689f6/spatial/A-1.log
7e13b74061328cb38002de86c89b160a49fe4d3df65f763fc0d8c691893803c2  earth-pair-aa0e5689f6/spatial/B-1.log
13e738331496f728bbbb6bc06dd410fce35254d5ef982c7a18f2d245dace2380  earth-fabric-houses/finalseam.log
1c1b910db930517d4581a670d3b8f40abde39df5e906136b0c438441b33d4780  earth-pair-ff1fb6d7d2/trial.json
4ddca2bf8bc5bf2d869cc7f85a1a2dcdde2b420ff6edb86a1ce6cb7eb11bedf5  earth-pair-ff1fb6d7d2/a/runtime.log
ec97d37ccc03bdc10f3a0234ce4c5269bb050f950013a4aa7f814ac034281296  earth-pair-ff1fb6d7d2/b/runtime.log
bf643a24ea5b2c103cd932ed2d7c2970531027557e0c59f29191345aa4878956  earth-pair-ff1fb6d7d2/server/runtime.log
7e13b74061328cb38002de86c89b160a49fe4d3df65f763fc0d8c691893803c2  earth-pair-ff1fb6d7d2/spatial/A-1.log
7e13b74061328cb38002de86c89b160a49fe4d3df65f763fc0d8c691893803c2  earth-pair-ff1fb6d7d2/spatial/B-1.log
fb5b338c8a5a061eb4f3fb790bd45e39afc678de74776447e15627930bdbe1f3  earth-fabric-houses/test_earth_building_plan.txt
5f249120800a505e62a0029013ce6357bf7587d594c148e9c0b0a95df38b1596  earth-fabric-houses/test_earth_fabric_compiler.txt
430882f252c7c322fc2dec0f29e0e517dfeae2a3a5991af2c348ad2f42a545ba  earth-fabric-houses/test_earth_fabric_space.txt
86020edeece257a572644b0035c98eb2b451a698c92df27d4a7469530abe4507  earth-fabric-houses/test_earth_towers.txt
```

</details>
