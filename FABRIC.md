# FABRIC · Физика конструкций

**База следующих опытов — `codex/fabric-unified-r1`.** Снимок R1 сохраняет
мастерскую и строительство, разрушение зданий, транспорт, лабораторию ферм
и расчёт опор. [Границы и исходные версии](docs/plans/FABRIC_UNIFIED_R1_RU.md)
· [Проверки сборки](validation/planet-unified/README.md)
· [План развития](docs/plans/FABRIC_SURVIVAL_ROADMAP_RU.md).

## Выбор опыта

| Опыт | Запуск в Windows | Что проверить |
|---|---|---|
| Сборки из Blender | [Редактор Blender](OPEN_BLENDER_FABRIC.cmd) · [Полигон](PLAY_BLENDER_ASSEMBLY.cmd) | [Материалы, толщина, крепления, разрыв](docs/network/PLANET_FABRIC_ASSEMBLY_RU.md) |
| Лира GT из Blender | [Полигон](PLAY_BLENDER.cmd) · [Показ](PLAY_BLENDER_DEMO.cmd) · [Модель](tools/research/fabric_blender/Lyra_GT.blend) | [Перенос в FABRIC](docs/network/PLANET_FABRIC_BLENDER_RU.md), стыки, повреждения и краш-тест |
| Большой седан S7–S10 | [Полигон](PLAY_SEDAN.cmd) · [Показ](PLAY_SEDAN_DEMO.cmd) · [Устройство](docs/network/PLANET_FABRIC_SEDAN_RU.md) | Управление, обстрел, краш-тесты, 1–100 тысяч ячеек |
| Дверь седана S6 | [Стенд](PLAY_DOOR.cmd) · [Показ](PLAY_DOOR_DEMO.cmd) · [Устройство](docs/network/PLANET_FABRIC_DOOR_RU.md) | Две обшивки, усилитель, стекло, петли и замок |
| Изогнутое крыло S1–S5 | [Стенд](PLAY_SHELL.cmd) · [Показ](PLAY_SHELL_DEMO.cmd) · [Устройство](docs/network/PLANET_FABRIC_SHELL_RU.md) | Вмятины, пробоины, контакт с колесом и отрыв болтов |
| Электромобиль | [Полигон](PLAY_EV.cmd) · [Показ](PLAY_EV_DEMO.cmd) · [Опыт](docs/network/PLANET_FABRIC_EV_RU.md) | Разгон, выстрелы, деформация, потеря привода и пересборка грида |
| Дома из трёх материалов | [Полигон](PLAY_BUILDINGS.cmd) · [Показ](PLAY_BUILDINGS_DEMO.cmd) · [Замеры](validation/planet-buildings/README.md) | Камень, бетон, сталь. 3 и 5 этажей, удары по несущим стенам |
| Изгиб балок | [Полигон](PLAY_BEAMS.cmd) · [Результаты](validation/planet-beam/README.md) | Камень, железо, сталь под одинаковыми ударами. Пробел бьёт в центр |
| Мост | [Отдельная сцена](scenes/research/fabric_bridge/open.ps1) | Нагрузка, разрыв раскоса, ремонт, восстановление состояния |
| Склад | [Демонстрация](PLAY_DEPOT_DEMO.cmd) | Вес, распределение реакций и повреждения опор |
| Мастерская | [Сборка двумя игроками](PLAY_WORKSHOP_DEMO.cmd) | Полка и дверь на петлях |
| Контейнеры | [Сундук](PLAY_CHEST_DEMO.cmd) · [Меню](PLAY_MENU_DEMO.cmd) · [Кассета](PLAY_TOOLBOX_DEMO.cmd) | Доступ, перенос вещей, крепление и компоновка |
| Помещение F13 | [Мастерская](PLAY_ROOM_DEMO.cmd) | Блоки, нагрузка, подпорки и ремонт |
| Кирпич | [Стена](PLAY_BRICKS_DEMO.cmd) · [Дом](PLAY_HOUSE_DEMO.cmd) · [100 домов](PLAY_HOUSE_DISTRICT.cmd) | Проход снаряда, отделение секций и покой |
| Завалы | [Поселение](PLAY_SETTLEMENT_DEMO.cmd) · [Ручной запуск](PLAY_SETTLEMENT.cmd) | Повторная стрельба, вторичные разрушения, извлечение материала |
| Бетон | [Стена](PLAY_MONOLITH_DEMO.cmd) · [Дом](PLAY_CONCRETE_HOUSE_DEMO.cmd) | Трещины, проёмы, несущие стены и перекрытия |
| Каскад | [Башня](PLAY_CASCADE_DEMO.cmd) · [10–40 этажей](PLAY_HIGHRISE_DEMO.cmd) | Передача нагрузки между этажами и повторная компиляция |
| Одновременная стрельба | [Залп восьми стрелков](PLAY_VOLLEY_DEMO.cmd) | [Одна пересборка за шаг](docs/network/PLANET_FABRIC_VOLLEY_RU.md), F для залпа, N для числа стрелков, C для выбора цели |
| Материалы и слои | [Сталь на камне](PLAY_LAYERS_DEMO.cmd) · [Ручной стенд](PLAY_LAYERS.cmd) | [Профили материалов](docs/network/PLANET_FABRIC_FACING_RU.md) · [Локальная пересборка](docs/network/PLANET_FABRIC_PATCHES_RU.md), M для сравнения стекла и картона, Q и E для смены образцов |
| Железо и сталь | [Два листа](PLAY_SHEET.cmd) · [Сравнение](PLAY_SHEET_DEMO.cmd) | [Прогиб и разрыв](docs/network/PLANET_FABRIC_SHEET_RU.md), парные удары, карта деформации |
| Серия по бетону | [Шесть попаданий](PLAY_SALVO_DEMO.cmd) | [Стрельба по кладке и плите](docs/network/PLANET_FABRIC_SALVO_RU.md), удержание ЛКМ, B для серии и 7 для крупного калибра |
| Бетонные блоки | [Стена](PLAY_MASONRY.cmd) · [Демонстрация](PLAY_MASONRY_DEMO.cmd) | [Перевязка и швы](docs/network/PLANET_FABRIC_MASONRY_RU.md), выбивание блока, отрыв секции, пробитие и покой |
| Пробитие и раскол | [Плита](PLAY_BREACH.cmd) · [Демонстрация](PLAY_BREACH_DEMO.cmd) | [Общая карта повреждений M1–M7 и N2](docs/network/PLANET_FABRIC_BREACH_RU.md), проход через пролом и повторные удары |
| Раскол N2 | [Клин](PLAY_FRACTURE.cmd) · [Демонстрация](PLAY_FRACTURE_DEMO.cmd) | [Разрыв связей](docs/network/PLANET_FABRIC_FRACTURE_RU.md), повторный раскол, четыре материала, валун и балка |
| Каменоломня | [Гранит](PLAY_ROCK.cmd) · [Демонстрация](PLAY_ROCK_DEMO.cmd) | [Сколы](docs/network/PLANET_FABRIC_ROCK_RU.md), потеря опоры, переход обломков в покой |
| Транспорт | [Полигон](PLAY_CRASH.cmd) · [Демонстрация](PLAY_CRASH_DEMO.cmd) | Деформация, слои, отказы внутренних узлов. X открывает разрез, U снимает груз, V сохраняет износ |

На новой машине нужны Python 3.11 и Godot 4.7.1 double версии a13da4feb.
Для графических сценариев Planet Duo установить локальные модели и анимации
Quaternius по [инструкции стенда](docs/network/PLANET_DUO_R2_RU.md).
Выполнить [импорт новой рабочей копии](docs/GODOT_LOCAL_TESTING_RU.md).
Внешние ресурсы и кеш Godot не включены в историю Git.

## Как продолжать

1. Начинать эксперимент с этой ветки. Для повторения исходных опытов
   использовать [перечень точных версий](tests/research/fabric_planet/unified_sources.json).
2. При изменении детали или материала проверять её исходный пример и связанные
   режимы. Для сравнения нагрузки сохранять исходные условия броска или выстрела.
3. Перед следующим общим снимком запустить [общую проверку](tests/research/fabric_planet/unified.py).
   Она проверяет историю, вызывает прежние тесты и поднимает временные процессы
   двух игроков только на время испытаний.

Исследовательские режимы запускаются раздельно. У них разные способы расчёта
и синхронизации. Смена физики по умолчанию в симуляторе потребует отдельной
интеграции, проверки сохранений, передачи состояния между регионами и бюджета
на нескольких одновременно активных конструкциях.
