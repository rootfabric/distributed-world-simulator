# Независимая проверка PLANET-ENV-R1

**FAIL · FIX_REQUIRED**. Риск MEDIUM. База `b6e2947a034f82ebefdeea80d8e0e880e9c7e50f`,
кандидат `9e9453eb38c4ec963646bff203d133ee12afd108`,
дерево `69392819bfc5b76bf19d6ae91f54e3ce55678931`. Роль Reviewer/Verifier.

## Блокирующее замечание

В `earth_flight_world.gd` метод `setup` записал климатическую цепочку в
унаследованную переменную `pipeline`. В процедурном мире наличие этой цепочки
означает готовность генерировать локальный меш. В игровом мире DEM компоненты
`local_surface` и `placement_system` отсутствуют. При старте M3 вызов
`EarthApp._spawn_explorer_at_canonical_spawn → EarthExplorer.activate →
teleport_to_direction → teleport_to_body_surface → prepare_surface_region`
проходит защиту на строке 255 `procedural_earth_world.gd`, переписывает
систему осей полигона и пытается назначить меш пустому узлу на строке 266.

Подтверждение из прогона Implementer в `validation/planet-environment/live.py`,
журнал `artifacts/earth-pair-fbbcfc99d7/server/runtime.log`, строки 8–20,
SHA-256 `a2a355dad4ebffeb43a906fc9a3dd3f2a9d62d78eabd00811c3a4ab6a4140ced`.

```
SCRIPT ERROR: Invalid assignment of property or key 'mesh' with value of type 'ArrayMesh' on a base object of type 'Nil'.
   at: prepare_surface_region (res://scripts/world/earth/procedural_earth_world.gd:266)
```

Нужно отделить климатический расчёт DEM от признака готовности процедурного
рендера. Проверить неизменность опоры и осей после `prepare_surface_region`
на DEM, повторить штатный старт M3 и клиентов на исправленном SHA.

## Что проверено независимо

Исходный код совпадал с SHA кандидата. После импорта в Windows на Godot
`4.7.1.stable.double.custom_build.a13da4feb` с отключённым мостом для headless
три запуска `--headless --path . --script res://tests/…` завершились с кодом 0
без ошибок движка.

| Проверка | Результат |
| --- | --- |
| `world/test_surface_climate.gd` | 0 ошибок, Земля +28,39 и +25,23 °C, Луна +120 и −170 °C |
| `unit/test_earth_generation_pipeline.gd` | PASS |
| `research/earth_flight/test_earth_mvp_terrain.gd` | PASS |

Проверил, что маска снега и плотности посадок зависят от средней температуры,
а дождь и снег используют текущую. Лунная карта и лунное освещение берут одно
направление на Солнце. В MVP плотность визуального покрова задаётся одной
пробой у камеры. Границы биомов в отдалении приближённые. Персистентная
экология и владение сетевым состоянием не менялись. Эти три теста пропускают
путь подготовки региона при активации персонажа, поэтому они не закрывают
обнаруженную ошибку. Независимый графический запуск не выполнялся.
