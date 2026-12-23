# EARTH-WORKSHOP-R6 · независимая проверка

**Verifier · HIGH · PASS** в пределах [поручения](../../docs/testing/EARTH_BUILD6_RU.md).

Код `422c278a28d8c20ad35b46cad4a37aa6f257bceb`, дерево `eb3245722318395d320b1d80822420c7c592ab1f`. Сверка с `28f70d88bbf5de7078cd427714021732db7010a3` показала изменения только в документации и свидетельствах. Отслеживаемые файлы при сверке чисты. Исполнитель подтвердил чистоту до запуска, неизменность scripts, tests и tools после него и код 0 для каждого из девяти запусков по [описанным командам](README.md).

- В Windows на Godot 4.7.1 double все шесть пар журналов исполнителя и первого Verifier совпали побайтно. В каждом наборе 1 085 проверок, 0 ошибок. Отдельные коды выхода повторов не сохранились.
- В трёх сессиях LIVE.2 исходные JSON побайтно совпали с опубликованными, SHA совпал с проверяемым. Все 54 команды и ревизии совпали с журналами. Сценарий сверяет строки сцены у обоих игроков после команд и каждого удара. Журналы событий подтверждают два клиента и процессы A и B. В девяти runtime.log признаков ошибок и аварий нет.
- [Материалы](materials.json) дали ревизию 13, поворот `yx`, смятие на 4 и 8 см, разрушение при 90 Дж/кг и копию из 104 деталей. [Крепления](mounts.json) дали ревизию 6 с отказом снять занятую опору. [Базовый сценарий](workshop.json) завершился на ревизии 21.

Эта сверка выполнена по сохранённым данным без новых запусков. Она не проверяет межрегиональные переходы, не снимает RED PC0 и не разрешает слияние.

<details>
<summary>SHA-256 журналов и результатов на указанном дереве</summary>

Файлы build6-* лежат в artifacts. Префикс с идентификатором запуска обозначает `artifacts/earth-pair-<идентификатор>/`. Для остальных файлов указан путь от этого отчёта. Сводки godot.txt и live2.txt совпали с исходными журналами после удаления абсолютного префикса каталога и концевых пробелов и нормализации переводов строк.

```text
5a2795106cc87d151eca849e53ac2bbd4ed9fad8d32d1bddfbdeb9c1f99e14a5  build6-build6.log = build6-verify.log
675aff89b041b33c4999ea1b2789093ea00cc227ad11eb3ca95cb1ebd656200c  build6-mount5.log = build6-verify-mount5.log
86c96b0cc7316b9b46900a46eb73579357c42d7176f257a1793585db06f20c60  build6-mesh4.log = build6-verify-mesh4.log
1a2f9880718ad534236e03dfdc5768d2dfe68a624cb1334f25d6a05082f6beb3  build6-editor3.log = build6-verify-editor3.log
ec5d5ced5d7d3976d17f6e6031508a87e2e3432e354eb6d06ec81aa727b67edf  build6-build2.log = build6-verify-build2.log
dae830f09988adb0b10d586ee37524e557615dfd5c43b48562b75796695f8c2d  build6-legacy.log = build6-verify-legacy.log
550230a5d02c683ee0134b69973829ffccd736c67d3b15d2887869f299904cf3  build6-materials.txt
05b99782e61d12dd4dca4432d4b1c0771ee07a120f2435ef1f0df8b3c5a568be  b5efde11f3/materials.json
219568c34dc52c9a9d0f372254b3df7c0b30ffdae5db64e5172185c211ef5905  b5efde11f3/spatial/events.jsonl
267600a645fedd437b497895bce412552ecabfbb867ec72c6d2e5bcd9c856cfe  b5efde11f3/a/runtime.log
cfbad034f083648da6d5fde1aa9bd50fabbe71d74c8c0421b3753201fd099e65  b5efde11f3/b/runtime.log
03da81238012a8c19d86e3572d4a5628845e3744e07013b80fb6569f36a8b1ad  b5efde11f3/server/runtime.log
6ae6b7aaa3dc09d5cd8eac01e0729c4cea034f60a426fba08b4a7ce00552822b  build6-mounts.txt
8faeef14caeeb3443106c9e040cd9de8d7fbf10213afffa0785f860366fb125f  57154394cd/mounts.json
461c5f6a2c74f7a44791ba530bb68678bc151989c6de54d5c545512417af1f13  57154394cd/spatial/events.jsonl
087b598c7c411872ccaf57ba103a29a0591611225e29a189dd2aba1bfa34f627  57154394cd/a/runtime.log
1027a76b03c1ab68494813dec7bd5613468e4fd1465dbf56cc63524c27c65021  57154394cd/b/runtime.log
8dda04f133f15cbf87d5ffafd005cdf6aa4ff7363b8a464e7f6dc8146ed3fe25  57154394cd/server/runtime.log
06f6f93f0d0bdab0e739db4064a14c59db37e1c070e2d935b604cf8e08507b8f  build6-regression.txt
8fac956308e5f585079bc45a057da5e18c8aeda933eed9c0d0d5df3cdc5777f5  b2c9122382/workshop.json
e3a4f1753c5c21c06761192acf06799eb9d378056de2a23ec9a780582ccaac74  b2c9122382/spatial/events.jsonl
24e129b69ce6e69c5013c830b4d7e5c70ab2306f0360622f4acca674095556f8  b2c9122382/a/runtime.log
cb4c0f6f1f96a50561a114e613892635ffa257274d28642d26aa9ef5b5b898b3  b2c9122382/b/runtime.log
795a1e5a88a38e6a60e77e79a9d04f8940ed87d358ecf5177f38d8dc0bb5e633  b2c9122382/server/runtime.log
66633e1bd5db2c7e9bac2579885bb940919bb2b732f6c0cfe9b667cc9b9dc4bb  godot.txt
551b4a71e8af7c903abe52be2282f98b269ebf3279dc55ff8351f27b8c0b392e  live2.txt
9ade8f4279aa19abeb8f5daa3cc5a5b0cf40133aac3a9069a141125ea1a0ab41  regions.jsonl
```

</details>
