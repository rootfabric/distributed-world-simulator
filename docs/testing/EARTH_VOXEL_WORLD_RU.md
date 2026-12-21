# Земля · объёмная копка

Поручение владельца 22 декабря 2026. Локальный кандидат CRITICAL на codex/earth-voxel-world-r1 от 75e6f37c5c7bd204d0550fddfae69b00562a4bd8. Проектный срез 2f24e415d955eb1cccf8b64cc5bfb2395a2112a1, реестр 82, Playtest R1. Старые ограничения приёмки сохраняются.

* WORLD-VIEW. Склейка видимой поверхности и объёмной сетки в scripts/world/earth/earth_dig_view.gd, earth_flight_world.gd, scripts/research/earth_flight/ground.gdshader.
* WORLD-MOTION. Сферическая карта, локальная вертикаль, перемещение, коллизии и камера в scripts/world/earth/earth_voxel_map.gd, scripts/actors/earth, scripts/app/earth_mvp_app.gd, earth_m3_remote_spectator_presenter.gd, scripts/runtime/networked_gameplay/services/player_movement_service.gd и spatial_lab/earth_link.gd.
* WORLD-FIELD. Хранилище, поле, генерация и сетевые изменения в scripts/research/surface_cave, scripts/world/earth и scripts/runtime/networked_gameplay/m3, инструменты, HUD и проверки в scripts/app, tools, tests, validation/earth-voxel-world-r1.
* Проверять два графических клиента LIVE2 и два региональных сервера на одном зафиксированном SHA. Сравнить геометрию, вид края, переходы, удалённый участок, глубокую выработку и восстановление состояния. Отдельные роли проверки. Без merge в main.
