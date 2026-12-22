# Земля · опора на воксели

Задание владельца от 22 декабря 2026, ветка codex/earth-voxel-world-r1 от 7418238bd012363d417ef83fbdc7faf3d9aae1c5. Реестр 82, срез 2f24e415d955eb1cccf8b64cc5bfb2395a2112a1, Playtest R1. Локальный кандидат HIGH, без смены контрольных полномочий.

* SUPPORT. В scripts/world/earth, scripts/research/fabric_planet, scripts/runtime/networked_gameplay и scripts/app связать опоры и столкновения зданий, обломков и поверхности. Подкоп и повторная активация после оседания. Сохранённый рельеф при входе.
* PROPS. В scripts/characters, scripts/app, scripts/runtime/networked_gameplay, scripts/world/earth учесть выемку для переносимых предметов на земле, подбора и выкладки. Сохранить владение M4.
* Проверки в tests, tools и validation/earth-voxel-world-r1/support. Сравнить с исходным поведением, проверить два клиента и оба региональных процесса, согласованность, передачу предметов и удар киркой. Раздельный разбор и проверка по SHA. Контрольные запреты на merge остаются.
