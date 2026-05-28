<p align="center">
  <a href="#-portugu%C3%AAs"><img src="https://img.shields.io/badge/-PT--BR-39d353?style=for-the-badge&labelColor=0d1117" alt="PT-BR"/></a>
  &nbsp;
  <a href="#-english"><img src="https://img.shields.io/badge/-EN-58a6ff?style=for-the-badge&labelColor=0d1117" alt="EN"/></a>
</p>

<p align="center">
  <img src="https://capsule-render.vercel.app/api?type=slice&color=0:0d1117,100:39d353&height=180&section=header&text=atomic-pg-dump&fontSize=38&fontColor=ffffff&animation=fadeIn&fontAlignY=42&desc=backup%20pg%20que%20n%C3%A3o%20gera%20arquivo%20de%2020%20bytes%20em%20sil%C3%AAncio&descAlignY=68&descSize=14" width="100%" />
</p>

<p align="center">
  <img src="https://readme-typing-svg.demolab.com/?lines=%24+matheus%40devops%3A~%24+atomic-pg-dump;%24+set+-o+pipefail%2C+atomic+mv%2C+gunzip+-t;%24+seu+backup+de+verdade%2C+n%C3%A3o+arquivo+de+20+bytes;%24+exit+code+diferente+pra+cada+jeito+de+falhar&font=Fira%20Code&size=18&pause=1200&color=39D353&center=true&vCenter=true&width=720&height=45" />
</p>

<a id="-português"></a>

## PT-BR

```bash
matheus@devops:~$ cat sobre.txt
```

Script de backup PostgreSQL que **não** gera arquivo de 20 bytes em silêncio quando algo dá errado.

```bash
PG_DATABASE=myapp PG_USER=myapp ./pg-dump-atomic.sh
```

```bash
matheus@devops:~$ ls stack/
```

![Bash](https://img.shields.io/badge/-Bash-0d1117?style=for-the-badge&logo=gnubash&logoColor=39d353) ![PostgreSQL](https://img.shields.io/badge/-PostgreSQL-0d1117?style=for-the-badge&logo=postgresql&logoColor=39d353) ![Docker](https://img.shields.io/badge/-Docker-0d1117?style=for-the-badge&logo=docker&logoColor=39d353) ![systemd](https://img.shields.io/badge/-systemd-0d1117?style=for-the-badge&logo=systemd&logoColor=39d353) ![cron](https://img.shields.io/badge/-cron-0d1117?style=for-the-badge&logo=linux&logoColor=39d353)

```bash
matheus@devops:~$ cat o-bug-que-isso-previne.txt
```

Entra em qualquer empresa pequena/média de sysadmin e roda:

```bash
ls -laS /var/backups/postgres/ | head -20
```

Ordena por tamanho, olha o fim. Se você vê arquivo de **exatamente 20 bytes** ou **80 bytes**, isso não é backup. É header de gzip vazio. O cron tá rodando há meses e ninguém percebeu.

Três jeitos disso acontecer:

1. **`pg_dump` falha mas `gzip` não.** O padrão clássico `pg_dump | gzip > file.sql.gz` é quebrado: `\$?` lê do gzip, que sai 0 porque comprimiu com sucesso… nada. Você precisa de `set -o pipefail`.

2. **A fonte se move.** Script original aponta pra `docker exec my-pg-container pg_dump ...`. Seis meses depois alguém renomeia ou recria o container. `docker exec` erra pra stderr, stdin do gzip vem vazio, vira arquivo de 20 bytes. Ninguém vê o stderr porque cron descarta.

3. **Disco enche no meio do dump.** gzip escreve stream parcial. O `.gz` descomprime parcial sem código de erro — o `psql` vai importar a primeira metade alegremente e sair com violation de constraint que parece bug de aplicação.

Eu mesmo já achei um server de produção onde o backup diário tava falhando em silêncio há **7 dias** porque o script apontava pra container que tinha sido deletado numa migração. O cron rodava. Os arquivos eram criados. Tinham 20 bytes. O fix desse repo teria pego no primeiro dia.

```bash
matheus@devops:~$ cat o-que-faz-diferente.txt
```

Seis garantias:

1. **`set -euo pipefail`** no topo. Falha do `pg_dump` sai do script com o exit code do `pg_dump`, não do gzip.
2. **Escreve em arquivo temp**, depois renomeia atomicamente. O backup bem-sucedido anterior continua intacto até o novo ser totalmente validado.
3. **Valida exit code.** Implícito via `set -e` + `pipefail`.
4. **Valida tamanho mínimo.** Default 1KB — qualquer `pg_dump` real produz mais que isso só com SETs e search_path. Pega o caso "pg_dump vazio".
5. **Valida integridade do gzip** com `gunzip -t`. Pega truncamento no meio, disco cheio, gzip morto por OOM.
6. **Retorna não-zero em qualquer falha.** Pra cron te mandar email. Pra seu monitor pegar. Pra você saber no dia 1, não no dia 7.

```bash
matheus@devops:~$ cat config.env
```

Tudo via env vars. Veja [`.env.example`](.env.example).

Obrigatórios:

```bash
PG_DATABASE=myapp
PG_USER=myapp
```

Escolhe um modo:

```bash
# Modo A: pg_dump roda nesse host, conecta no PG via TCP/socket
PG_MODE=local
PG_HOST=127.0.0.1
PG_PORT=5432
PGPASSWORD=... # ou use ~/.pgpass

# Modo B: pg_dump roda dentro de um container via docker exec
PG_MODE=docker
PG_CONTAINER=my-postgres
```

Output:

```bash
BACKUP_DIR=./backups
BACKUP_NAME=myapp.sql.gz
LOG_FILE=./backups/backup.log
MIN_SIZE_BYTES=1024
```

```bash
matheus@devops:~$ ./run.sh
```

### Manual

```bash
chmod +x pg-dump-atomic.sh
source .env # ou exporta as vars
./pg-dump-atomic.sh
```

Exit codes:

| Code | Significado |
|---|---|
| 0 | Backup escrito e verificado |
| 1 | Falha genérica (erro não tratado pego pelo `set -e`) |
| 2 | Config inválida (ex.: `PG_MODE=docker` sem `PG_CONTAINER`) |
| 3 | Arquivo temp não foi criado (raro; geralmente `pg_dump` falhou de um jeito que o pipefail perdeu) |
| 4 | Dump produziu arquivo abaixo do tamanho mínimo |
| 5 | `gunzip -t` rejeitou o `.gz` resultante |

### Como cron job

```cron
0 4 * * * /usr/local/bin/pg-dump-atomic.sh >> /var/log/pg-dump.log 2>&1
```

O `>> ... 2>&1` importa: por default cron manda stderr mas não stdout, e o script loga OK em stderr (pra aparecer no email do cron também). Ou usa a unit systemd abaixo se quiser log nativo no journal.

### Como systemd timer

```bash
sudo install -m 755 pg-dump-atomic.sh /usr/local/bin/pg-dump-atomic.sh
sudo cp systemd/pg-dump-atomic.{service,timer} /etc/systemd/system/
sudo cp .env.example /etc/atomic-pg-dump.env
sudo chmod 600 /etc/atomic-pg-dump.env
sudo nano /etc/atomic-pg-dump.env

sudo mkdir -p /var/lib/atomic-pg-dump
sudo chown postgres:postgres /var/lib/atomic-pg-dump

sudo systemctl daemon-reload
sudo systemctl enable --now pg-dump-atomic.timer

# Dispara uma vez pra verificar
sudo systemctl start pg-dump-atomic.service
sudo journalctl -u pg-dump-atomic.service -n 20
```

```bash
matheus@devops:~$ cat testando.txt
```

O teste de verdade é restaurar. Pega um backup recente qualquer e despeja de volta:

```bash
gunzip -c backups/myapp.sql.gz | psql -h test-pg -U postgres -d myapp_restored
```

Também dá pra forçar cada caminho de falha pra verificar que o script pega:

```bash
# Força "fonte sumiu" (vai cair em exit 4 ou 5)
PG_DATABASE=does-not-exist ./pg-dump-atomic.sh

# Força falha de tamanho mínimo (vai cair em exit 4)
MIN_SIZE_BYTES=999999999 ./pg-dump-atomic.sh

# Força falha de integridade do gzip (trunca manualmente após um run ok)
./pg-dump-atomic.sh
truncate -s 200 backups/myapp.sql.gz
gunzip -t backups/myapp.sql.gz # isso é o que o script roda internamente
```

```bash
matheus@devops:~$ cat o-que-nao-faz.txt
```

- **Criptografia** — pipa o output por `gpg` ou `age` se você precisar em repouso. O script escreve em disco e depois `mv`, então insere a criptografia entre `pg_dump` e `gzip`, ou como pós-passo antes do `mv`.
- **Upload off-site** — preocupação separada; encadeia uma segunda unit/cron depois dessa. Fazer inline faria com que o backup local ficasse refém do S3 estar lento.
- **Rotação / retenção** — non-goal explícito. `BACKUP_NAME` é fixo; cada run sobrescreve o anterior. Se precisa de retenção de 7 dias, muda `BACKUP_NAME` pra incluir `\$(date +%F)` e adiciona um `find ... -mtime +7 -delete` depois do `mv`.
- **Múltiplos bancos** — chama o script uma vez por banco num wrapper. Mantém o sucesso/falha de cada backup independente.
- **Point-in-time recovery** — isso é WAL archiving, não `pg_dump`. Usa `pgBackRest` ou `wal-g` se precisa.

```bash
matheus@devops:~$ cat LICENSE
```

MIT. Veja [LICENSE](LICENSE).

```bash
matheus@devops:~$ contact
```

[![LinkedIn](https://img.shields.io/badge/-LinkedIn-0d1117?style=for-the-badge&logo=linkedin&logoColor=39d353)](https://www.linkedin.com/in/matheus-henrique-prates-586328234/)
[![Email](https://img.shields.io/badge/-Email-0d1117?style=for-the-badge&logo=gmail&logoColor=39d353)](mailto:mathues12398henrique@gmail.com)

```bash
matheus@devops:~$ _
```

---

<a id="-english"></a>

## EN

```bash
matheus@devops:~$ cat about.txt
```

A PostgreSQL backup script that does **not** silently produce 20-byte files when something is wrong.

```bash
PG_DATABASE=myapp PG_USER=myapp ./pg-dump-atomic.sh
```

```bash
matheus@devops:~$ ls stack/
```

![Bash](https://img.shields.io/badge/-Bash-0d1117?style=for-the-badge&logo=gnubash&logoColor=39d353) ![PostgreSQL](https://img.shields.io/badge/-PostgreSQL-0d1117?style=for-the-badge&logo=postgresql&logoColor=39d353) ![Docker](https://img.shields.io/badge/-Docker-0d1117?style=for-the-badge&logo=docker&logoColor=39d353) ![systemd](https://img.shields.io/badge/-systemd-0d1117?style=for-the-badge&logo=systemd&logoColor=39d353) ![cron](https://img.shields.io/badge/-cron-0d1117?style=for-the-badge&logo=linux&logoColor=39d353)

```bash
matheus@devops:~$ cat the-bug-this-exists-to-prevent.txt
```

Walk into any small/mid sysadmin shop and run this:

```bash
ls -laS /var/backups/postgres/ | head -20
```

Sort by size, look at the bottom. If you see files that are **exactly 20 bytes** or **exactly 80 bytes**, those are not backups. Those are empty gzip headers. The cron has been running for months and nobody noticed.

Three ways this happens: `pg_dump` fails but `gzip` doesn't, the source moves (container renamed), or disk fills mid-dump. The first one needs `set -o pipefail`; the others need explicit size + integrity checks.

I personally found a production server where the daily backup script had been silently failing for **7 days** because the script was targeting a container that had been deleted during a migration. The fix that ships in this repo would have caught it on the first day.

```bash
matheus@devops:~$ cat what-this-does-differently.txt
```

Six guarantees:

1. **`set -euo pipefail`** at the top. A `pg_dump` failure exits with `pg_dump`'s exit code, not gzip's.
2. **Writes to a temp file**, then renames atomically. The previous successful backup stays intact until the new one is fully validated.
3. **Validates exit code.** Implicit via `set -e` + `pipefail`.
4. **Validates minimum size.** Defaults to 1KB — any plausibly-real `pg_dump` produces more than that just from SET statements. Catches the "empty pg_dump" case.
5. **Validates gzip integrity** with `gunzip -t`. Catches mid-stream truncation, disk-full, kernel-OOM-killed-gzip-halfway.
6. **Returns non-zero on any failure.** So cron actually mails you. So your monitoring picks it up.

```bash
matheus@devops:~$ cat config.env
```

All via env vars. See [`.env.example`](.env.example).

Required:

```bash
PG_DATABASE=myapp
PG_USER=myapp
```

Pick a mode:

```bash
# Mode A: pg_dump runs on this host, connects to PG over TCP/socket
PG_MODE=local
PG_HOST=127.0.0.1
PG_PORT=5432
PGPASSWORD=... # or use ~/.pgpass

# Mode B: pg_dump runs inside a container via docker exec
PG_MODE=docker
PG_CONTAINER=my-postgres
```

Output:

```bash
BACKUP_DIR=./backups
BACKUP_NAME=myapp.sql.gz
LOG_FILE=./backups/backup.log
MIN_SIZE_BYTES=1024
```

```bash
matheus@devops:~$ ./run.sh
```

### Manually

```bash
chmod +x pg-dump-atomic.sh
source .env # or export the vars
./pg-dump-atomic.sh
```

Exit codes:

| Code | Meaning |
|---|---|
| 0 | Backup written and verified |
| 1 | Generic failure (any unhandled error caught by `set -e`) |
| 2 | Invalid config (e.g., `PG_MODE=docker` without `PG_CONTAINER`) |
| 3 | Temp file was not created (rare; usually means `pg_dump` failed in a way pipefail somehow missed) |
| 4 | Dump produced a file below the size floor |
| 5 | `gunzip -t` rejected the resulting `.gz` |

### As a cron job

```cron
0 4 * * * /usr/local/bin/pg-dump-atomic.sh >> /var/log/pg-dump.log 2>&1
```

The `>> ... 2>&1` is important: by default cron mails stderr but not stdout, and the script logs OK lines to stderr (so they show up in the cron mail too).

### As a systemd timer

```bash
sudo install -m 755 pg-dump-atomic.sh /usr/local/bin/pg-dump-atomic.sh
sudo cp systemd/pg-dump-atomic.{service,timer} /etc/systemd/system/
sudo cp .env.example /etc/atomic-pg-dump.env
sudo chmod 600 /etc/atomic-pg-dump.env
sudo nano /etc/atomic-pg-dump.env

sudo mkdir -p /var/lib/atomic-pg-dump
sudo chown postgres:postgres /var/lib/atomic-pg-dump

sudo systemctl daemon-reload
sudo systemctl enable --now pg-dump-atomic.timer

# Trigger once to verify
sudo systemctl start pg-dump-atomic.service
sudo journalctl -u pg-dump-atomic.service -n 20
```

```bash
matheus@devops:~$ cat testing.txt
```

The real test is restoring it. Pick a random recent backup and pipe it back in:

```bash
gunzip -c backups/myapp.sql.gz | psql -h test-pg -U postgres -d myapp_restored
```

You can also force each failure path to verify the script catches it.

```bash
matheus@devops:~$ cat what-this-does-not-do.txt
```

- **Encryption** — pipe through `gpg` or `age` if you need it at rest.
- **Off-site upload** — separate concern; chain a second unit/cron after this one.
- **Rotation / retention** — explicit non-goal. `BACKUP_NAME` is fixed; each run overwrites the prior.
- **Multiple databases** — call the script once per database in a wrapper.
- **Point-in-time recovery** — that's WAL archiving, not `pg_dump`. Use `pgBackRest` or `wal-g`.

```bash
matheus@devops:~$ cat LICENSE
```

MIT. See [LICENSE](LICENSE).

```bash
matheus@devops:~$ contact
```

[![LinkedIn](https://img.shields.io/badge/-LinkedIn-0d1117?style=for-the-badge&logo=linkedin&logoColor=39d353)](https://www.linkedin.com/in/matheus-henrique-prates-586328234/) [![Email](https://img.shields.io/badge/-Email-0d1117?style=for-the-badge&logo=gmail&logoColor=39d353)](mailto:mathues12398henrique@gmail.com)

```bash
matheus@devops:~$ _
```

<p align="center">
  <img src="https://capsule-render.vercel.app/api?type=waving&color=0:39d353,100:0d1117&height=120&section=footer" width="100%" />
</p>
