# osp-launch

Меню в консоли: выбрал проект — выбрал команду — открылось окно, где надо и с чем надо.

Написано для себя, чтобы не набирать каждый раз одно и то же: перейти в папку проекта,
поднять нужную версию PHP через OSPanel, запустить `composer install`, `npm run dev`,
открыть терминал или Claude. Всё это лежит в одном ini-файле, а не в голове.

К OSPanel не привязано: он включается отдельной настройкой у тех директорий, где он реально
нужен. Для остальных это просто список проектов с набором команд.

```
Проекты

UP/DOWN — навигация, Enter — выбрать, Esc/q — выход

OSPanel — сайты
  >   korm
      llm                        [нет .osp\project.ini]
      neuromind
      neuromind/frontend
      neuromind/backend

Android Studio
      Converter
```

## Что нужно

Windows и встроенный PowerShell (5.1 подойдёт). OSPanel — только если он у вас есть.

## Как запустить

1. Положить папку куда удобно.
2. Открыть `osp-launch.ini` и вписать свои директории с проектами.
3. Запустить `osp-launch.cmd` (или сделать на него ярлык и вынести куда угодно).

Всё. Дальше стрелки и Enter.

## Настройка

Единственный файл настройки — `osp-launch.ini`. В нём три вида секций.

### Директория с проектами

Одна секция — одна папка, внутри которой лежат проекты.

```ini
[dir:C:\OSPanel\home]
title    = OSPanel — сайты
osp      = yes
subdirs  = frontend, backend
commands = claude, php, composer-install, npm-run, terminal, explorer

[dir:D:\projects]
title    = Всякое
commands = claude, npm-install, npm-run, terminal, explorer
```

Полезные ключи:

| ключ | что делает |
|---|---|
| `title` | заголовок группы в списке |
| `commands` | какие команды показывать и в каком порядке |
| `subdirs` | показывать подпапки проекта отдельными пунктами (`frontend, backend` или `auto`) |
| `subdirs_markers` | для `auto`: по каким файлам считать подпапку проектом (по умолчанию `package.json, composer.json`) |
| `exclude` / `include` | что не показывать / показывать только это (можно с `*`) |
| `enabled = no` | временно выключить директорию |
| `osp = yes` | это проекты OSPanel: появляются PHP-команды и пометка про `.osp/project.ini` |
| `osp_modules` | откуда брать список версий PHP (по умолчанию `C:\OSPanel\modules`) |
| `php_mode` | `ini` — брать версию из `project.ini`, `select` — всегда спрашивать |

Общие значения для всех директорий можно вынести в `[defaults]`.

### Команда

Тоже секция. Можно поправить готовую, можно дописать свою.

```ini
[command:composer-install]
title   = composer install
shell   = cmd
keep    = yes
php     = ini
if_file = composer.json
run     = composer install
```

| ключ | что делает |
|---|---|
| `title` | текст пункта меню |
| `shell` | `cmd`, `powershell`, `pwsh` или `none` (запустить программу без консоли) |
| `keep` | оставлять окно открытым после команды |
| `run` | что выполнить. Ключ можно повторить — команды пойдут по очереди в одном окне |
| `php` | `ini` — взять версию из `project.ini`, `select` — спросить. Перед командой сам добавится `osp add` |
| `select` | показать список и подставить выбор в `${select}` (`npm-scripts`, `php`, `list:a,b,c`) |
| `ask` | спросить текст и подставить в `${input}` |
| `if_file`, `if_dir`, `if_npm_script` | показывать пункт, только если это есть в проекте |

Подстановки: `${path}` `${project}` `${name}` `${folder}` `${sub}` `${root}` `${php}` `${osp_ini}`
`${select}` `${input}` — полный список с пояснениями лежит в шапке ini.

## Как этим пользуются

**Просто список проектов.** Одна секция `[dir:...]`, в `commands` — `claude, terminal, explorer`.
Меню вместо блужданий по проводнику.

**PHP-проекты в OSPanel.** `osp = yes` — и в меню появляются «PHP shell», `composer install`
и `composer update`. Версия PHP берётся из `.osp/project.ini` проекта, а если её там нет —
спросит, какую поднять. Открывается cmd, где уже выполнен `osp add php-8.4`, и следом ваша команда.

**Фронт и бэк в одном репозитории.** `subdirs = frontend, backend` — и они станут отдельными
пунктами со своими командами: у фронта появится npm, у бэка composer. Или `subdirs = auto`,
чтобы искать по наличию `package.json` / `composer.json`.

**Свои команды.** Всё, что вы набираете руками, можно положить в ini:

```ini
[command:artisan]
title   = php artisan ...
shell   = cmd
keep    = yes
php     = ini
if_file = artisan
ask     = Аргументы artisan
run     = php artisan ${input}

[command:git-commit]
title  = git add + commit
shell  = cmd
keep   = yes
if_dir = .git
ask    = Текст коммита
run    = git add -A
run    = git commit -m "${input}"

[command:code]
title = Открыть в VS Code
shell = none
run   = code "${path}"
```

Добавили id в `commands` нужной директории — пункт появился в меню.

## Файлы

| файл | зачем |
|---|---|
| `osp-launch.cmd` | точка входа, на неё делается ярлык |
| `osp-launch.ps1` | само меню и вся логика |
| `osp-launch.ini` | настройки |
| `osp-launch-spawn.vbs` | помощник запуска окон, см. ниже |

`OSPanel Launcher.lnk` — просто ярлык на `osp-launch.cmd`, лежит рядом для удобства.
Внутри ярлыка абсолютный путь, так что у себя проще сделать свой.

## Пара граблей, на которые я уже наступил

**`osp-launch-spawn.vbs` удалять нельзя.** `osp.bat` первым делом зовёт `getparent.exe` и
отказывается работать, если родительский процесс — `powershell.exe`: «Работа в PowerShell не
поддерживается». А меню как раз крутится в PowerShell. Поэтому окна `cmd` открываются через
wscript — родителем становится он. Если очень надо, поведение меняется ключом `spawn`
у конкретной команды.

**Кодировки.** `osp-launch.ps1` и `osp-launch.ini` должны быть в UTF-8 **с BOM** — иначе
PowerShell 5.1 прочитает их как ANSI и кириллица развалится. А `osp-launch.cmd`, наоборот,
только ASCII и без BOM: после `chcp 65001` cmd дочитывает файл в новой кодировке, и любой
кириллический комментарий превратится в мусор, который он попробует выполнить.

**Комментарии в ini — только отдельной строкой.** `;` и `#` в конце строки не отрезаются,
потому что они могут быть частью команды.
