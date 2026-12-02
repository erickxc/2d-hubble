# API do Zabbix para um sistema de avisos

Guia para quem for montar um sistema de avisos em cima do monitoramento da 2D: mandar mensagem no WhatsApp, e-mail,
Teams ou tela própria quando um produto cair, ficar lento ou começar a dar erro.

Versão de 02/12/2026. Tudo aqui foi testado no Zabbix da VPS 187 (versão 7.0.32), em modo de leitura.

---

## 1. A ideia em uma frase

O Zabbix **já decide** o que é problema, pelos alertas (gatilhos) configurados nele. O sistema de avisos **não precisa
calcular nada**. Ele só precisa de duas coisas:

1. perguntar ao Zabbix o que começou ou terminou;
2. mandar a mensagem para as pessoas certas.

Existem dois jeitos de montar isso:

| Jeito | Como funciona | Quando usar |
|---|---|---|
| **A. Perguntar de tempos em tempos** (recomendado para começar) | O seu sistema chama a API do Zabbix a cada 1 minuto e pergunta "o que aconteceu desde a última vez?" | Fácil de montar e testar; não mexe em nada no Zabbix; o seu sistema controla tudo |
| **B. O Zabbix avisa sozinho** (webhook) | O próprio Zabbix chama um endereço do seu sistema na hora em que o problema começa ou termina | Aviso instantâneo; mas exige configurar "Tipo de mídia" e "Ação" no Zabbix, com login de admin |

O jeito A está detalhado nas seções 3 a 7. O jeito B está na seção 8.

---

## 2. Conceitos que aparecem na API

| Termo | O que é | Exemplo |
|---|---|---|
| **Host** | Uma "coisa" monitorada: um produto, uma VPS ou um banco | `2d-apura` (Apura), `vps-187` (VPS 187), `pg-dw` (Banco DW) |
| **Gatilho** (trigger) | A regra que diz quando algo é problema | "Apura fora do ar", "Muitos erros nos logs: Evolution 2D" |
| **Problema** | Um gatilho que **está** disparado agora | O Metabase está fora do ar desde 01/12 |
| **Evento** | O registro de quando um gatilho mudou de estado: virou problema (`value = 1`) ou voltou ao normal (`value = 0`) | "15:22 – Container parado"; "15:23 – resolvido" |
| **Gravidade** (severity / priority) | O quanto o problema é sério, de 0 a 5 (tabela abaixo) | 4 = Alta |
| **Etiqueta** (tag) | Pares nome/valor colados no problema, que ajudam a filtrar | `projeto = Evolution 2D`, `vps = 187` |

### Gravidades

| Número | Nome no Zabbix (pt-BR) | Sugestão de aviso |
|---|---|---|
| 0 | Não classificada | Não avisar |
| 1 | Informação | Não avisar (ex.: "System name has changed") |
| 2 | Atenção | Só registrar, sem mandar mensagem |
| 3 | Média | Avisar o responsável do produto (ex.: muitos erros nos logs, coletor parado) |
| 4 | Alta | Avisar o responsável e o grupo de TI (ex.: site fora do ar, banco DW fora do alcance) |
| 5 | Desastre | Avisar todo mundo, inclusive fora do horário |

### Etiquetas que já existem nos alertas da 2D

| Etiqueta | Valores | Para que serve |
|---|---|---|
| `projeto` | nome do produto, ex.: `Apura`, `Evolution 2D`, `Metabase` | Mandar o aviso para o time daquele produto |
| `vps` | `187` ou `77` | Saber em qual máquina está o problema |
| `scope`, `component`, `class`, `target` | vêm dos modelos oficiais do Zabbix (ex.: `scope = availability`) | Filtros finos; podem ser ignorados no começo |

---

## 3. Endereço e acesso

**Endereço** (um só para tudo; a API é do tipo JSON-RPC, não tem uma "rota" por recurso):

```
POST http://187.77.56.125:6710/api_jsonrpc.php        (de fora da VPS)
POST http://127.0.0.1:8080/api_jsonrpc.php            (de dentro da VPS 187)
Content-Type: application/json-rpc
Authorization: Bearer <token>
```

O que muda de uma consulta para outra é o campo `method` do corpo. Por isso, neste documento, cada **método** faz o
papel de uma "rota".

### O token (chave de acesso)

- **Crie um usuário só para o sistema de avisos.** Por exemplo, `avisos`, com papel "User" (só leitura). Coloque-o
  num grupo que tenha **leitura** nos grupos de hosts que interessam: `2D · Projetos`, `2D · VPS`, `2D Lens`,
  `2D Lens · Clientes`, `2D Apura · Clientes` e `2D Apura · Grupos`. Gere um token de API para esse usuário em
  *Usuários → Tokens de API*.
- **Não use** o token do usuário Admin nem o token que os coletores usam nas VPS. Eles podem alterar o Zabbix, e um
  sistema de avisos só precisa ler.
- **O token nunca vai para o GitHub.** O repositório `2d-hubble` é público. Guarde o token numa variável de ambiente
  ou no cofre do sistema.
- **Cuidado com o endereço sem HTTPS.** Hoje o Zabbix responde por `http://`, sem criptografia: o token passa aberto
  pela internet. Enquanto o HTTPS do Zabbix não sai (pendência 6 do `docs/PENDENCIAS.md`), prefira rodar o sistema de
  avisos **dentro da VPS 187** e usar `http://127.0.0.1:8080`.

### Formato do pedido e da resposta

Pedido:

```json
{ "jsonrpc": "2.0", "method": "problem.get", "params": { "recent": false }, "id": 1 }
```

Resposta certa:

```json
{ "jsonrpc": "2.0", "result": [ ... ], "id": 1 }
```

Resposta com erro, por exemplo token vencido ou sem permissão:

```json
{ "jsonrpc": "2.0", "error": { "code": -32602, "message": "Invalid params.", "data": "Not authorized." }, "id": 1 }
```

Os detalhes do formato:

- **HTTP 200 mesmo com erro.** A resposta volta com código HTTP 200 até quando dá erro. Sempre confira se existe o
  campo `error`.
- **Números vêm como texto.** Todos chegam entre aspas (`"severity": "3"`). Converta antes de comparar.
- **Datas vêm em segundos Unix (UTC).** Exemplo: `"clock": "1796236202"`. Para mostrar aos usuários, converta para
  o horário de Brasília e use o formato dd/mm/aaaa hh:mm.

---

## 4. As rotas (métodos) que um sistema de avisos usa

### 4.1 `apiinfo.version` — o Zabbix está no ar?

Não precisa de token. Serve para o seu sistema conferir se o Zabbix responde.

```json
{ "jsonrpc": "2.0", "method": "apiinfo.version", "params": {}, "id": 1 }
```

Resposta: `"result": "7.0.32"`.

Se essa chamada falhar, **o próprio monitoramento caiu**. O sistema de avisos deve avisar isso por conta própria, com
uma mensagem como "não consigo falar com o Zabbix há 5 minutos", porque nesse caso nenhum outro aviso vai chegar.

### 4.2 `event.get` — o que começou e o que terminou (a rota principal)

É a rota para perguntar "o que aconteceu desde a última vez?". Cada evento é um começo (`value = 1`) ou um fim
(`value = 0`) de problema.

```json
{
  "jsonrpc": "2.0", "method": "event.get", "id": 1,
  "params": {
    "source": 0, "object": 0,
    "eventid_from": "3614",
    "output": ["eventid", "clock", "name", "severity", "value", "r_eventid", "objectid", "acknowledged", "suppressed"],
    "selectHosts": ["host", "name"],
    "selectTags": "extend",
    "sortfield": ["eventid"], "sortorder": "ASC"
  }
}
```

| Parâmetro | Para quê |
|---|---|
| `source: 0, object: 0` | Só eventos de gatilhos; ficam de fora descoberta, autorregistro e eventos internos |
| `eventid_from` | Só eventos a partir deste número. Guarde o maior `eventid` que você já processou e peça o próximo |
| `selectHosts` | Traz o host (produto ou VPS) junto, para montar a mensagem |
| `selectTags` | Traz as etiquetas (`projeto`, `vps`) para decidir para quem mandar |
| `sortorder: ASC` | Do mais antigo para o mais novo, para processar na ordem certa |

Resposta real (02/12/2026):

```json
[
  {
    "eventid": "3613", "clock": "1796236202",
    "name": "Muitos erros nos logs: Evolution 2D",
    "severity": "3", "value": "1", "r_eventid": "0", "objectid": "25496",
    "acknowledged": "0", "suppressed": "0",
    "hosts": [ { "hostid": "10695", "host": "2d-evolution-2d", "name": "Evolution 2D" } ],
    "tags": [ { "tag": "vps", "value": "187" }, { "tag": "projeto", "value": "Evolution 2D" } ]
  }
]
```

| Campo | Significado |
|---|---|
| `eventid` | Número único do evento. Use para não avisar duas vezes |
| `value` | `1` = problema começou; `0` = voltou ao normal |
| `objectid` | O número do gatilho. O começo e o fim do mesmo problema têm o mesmo `objectid`: é assim que se liga o "resolveu" ao aviso que foi mandado |
| `r_eventid` | No evento de começo: o número do evento que o resolveu (`0` enquanto não resolveu) |
| `severity` | Gravidade, de 0 a 5 |
| `suppressed` | `1` = problema silenciado por manutenção programada; não avise |
| `acknowledged` | `1` = alguém já marcou como visto no Zabbix |

### 4.3 `problem.get` — o que está com problema agora

Lista **só os problemas abertos**. Serve para:

- a primeira carga, quando o sistema de avisos liga;
- uma tela "o que está quebrado agora".

```json
{
  "jsonrpc": "2.0", "method": "problem.get", "id": 1,
  "params": {
    "recent": false,
    "severities": [3, 4, 5],
    "output": "extend", "selectTags": "extend",
    "sortfield": ["eventid"], "sortorder": "DESC"
  }
}
```

- **`recent: false`.** Só os problemas ainda abertos. Com `true`, vêm também os resolvidos há pouco tempo.
- **`severities`.** Filtra pela gravidade. No exemplo: Média, Alta e Desastre.
- **Filtro por etiqueta.** Para pegar só os problemas de um produto:
  `"tags": [{ "tag": "projeto", "value": "Apura", "operator": 1 }]` (operador 1 = igual).
- **Limite:** `problem.get` **não devolve o host**. Para saber o produto, use o `objectid` (número do gatilho) em
  `trigger.get` com `selectHosts`, ou use a etiqueta `projeto`.

### 4.4 `trigger.get` — os alertas com o produto e a gravidade

Traz o gatilho, o host e o texto já com os nomes preenchidos. É útil para montar a mensagem a partir do `objectid` de
um evento.

```json
{
  "jsonrpc": "2.0", "method": "trigger.get", "id": 1,
  "params": {
    "triggerids": ["25496"],
    "output": ["triggerid", "description", "priority", "lastchange", "comments", "url"],
    "selectHosts": ["host", "name"],
    "expandDescription": true
  }
}
```

Para ver **todos os alertas disparados agora**, junto com o host, troque `triggerids` por:
`"only_true": true, "filter": { "value": 1 }, "monitored": true`.

### 4.5 `host.get` e `hostgroup.get` — o catálogo

Servem para montar, na tela do sistema de avisos, a lista de produtos e para quem vai cada aviso.

```json
{ "jsonrpc": "2.0", "method": "host.get", "id": 1,
  "params": { "output": ["hostid", "host", "name", "status"], "selectHostGroups": ["name"], "selectTags": "extend" } }
```

Hosts principais da 2D:

- **Um host por site de produto**, com o nome técnico `2d-<produto>`:
  - na 187: `2d-apura`, `2d-lens`, `2d-pregao`, `2d-2d-hub`, `2d-alcance`, `2d-harmonizacao`, `2d-opti-web-187`,
    `2d-evolution-2d`;
  - na 77: `2d-price`, `2d-metabase`, `2d-minio`, `2d-raptor`, `2d-578`, `2d-controle-darj-v2`, `2d-book-tevah`,
    `2d-2d-acessos-api`.
- **As máquinas:** `vps-187` e `vps-77`.
- **Os bancos:** `pg-dw` (Banco DW), `pg-2d-hub` e `pg-zabbix`.
- **O próprio Zabbix:** `Zabbix server`.

### 4.6 `item.get` + `history.get` — detalhes para enriquecer o aviso

Opcional. Servem para colocar na mensagem **as últimas linhas de erro** do produto. Por exemplo: "Muitos erros nos
logs: Evolution 2D — último erro: ...".

```json
{ "jsonrpc": "2.0", "method": "item.get", "id": 1,
  "params": { "host": "2d-evolution-2d", "filter": { "key_": "app.log.erro" }, "output": ["itemid", "value_type"] } }
```

Depois, com o `itemid` e o `value_type` devolvidos:

```json
{ "jsonrpc": "2.0", "method": "history.get", "id": 2,
  "params": { "itemids": ["53717"], "history": 4, "sortfield": "clock", "sortorder": "DESC", "limit": 5, "output": "extend" } }
```

O que cada parte significa:

- **`history`** é o `value_type` do item: 0 = número com vírgula, 3 = número inteiro, 4 = texto.
- **Itens úteis em cada host de produto:**
  - `app.log.erro`: as linhas de erro;
  - `app.log.erros`: quantas linhas de erro por rodada;
  - `produto.cpu`: CPU do produto;
  - `produto.memoria`: memória do produto;
  - `site.tempo`: tempo de resposta do site.

### 4.7 `event.acknowledge` — marcar como visto (opcional, exige escrita)

Serve para quando o sistema de avisos tiver um botão "Estou vendo" ou "Resolvi". Ele marca o problema como visto no
Zabbix e grava um comentário. **Exige que o usuário do token tenha permissão de escrita no host.** Só use se
precisar; para apenas avisar, a leitura basta.

```json
{ "jsonrpc": "2.0", "method": "event.acknowledge", "id": 1,
  "params": { "eventids": ["3613"], "action": 6, "message": "Visto por Erick pelo sistema de avisos" } }
```

O campo `action` é a soma das ações: 2 = marcar como visto, 4 = adicionar mensagem. O 6 do exemplo faz as duas
coisas.

---

## 5. Como o sistema de avisos deve funcionar (jeito A, passo a passo)

1. **Ao ligar.** Chame `problem.get` com `recent: false` para saber o que já está aberto. Guarde esses problemas como
   "já avisados" (ou mande um resumo único: "Problemas abertos agora: ..."). Guarde também o **maior `eventid`** visto.
2. **A cada 1 minuto.** Chame `event.get` com `eventid_from` = maior `eventid` guardado + 1.
3. **Para cada evento novo**, nesta ordem:
   - **Pule** se `suppressed = 1` (manutenção) ou se a gravidade for menor que a mínima (sugestão: 3).
   - **Se `value = 1` (começou):** espere 2 minutos antes de mandar. Se nesse meio-tempo chegar o evento de fim com o
     mesmo `objectid`, **não mande nada**. Isso evita aviso de problema que some sozinho em segundos. Foi o que
     aconteceu em 02/12 às 15:22: seis alertas de "Container parado" resolveram em menos de 10 segundos.
   - **Se `value = 0` (resolveu):** se o começo daquele `objectid` foi avisado, mande "Resolvido: <nome> (durou
     X min)".
   - Guarde o `eventid` como processado.
4. **Para quem mandar.** Use a etiqueta `projeto` (time do produto) e a gravidade (seção 2). Monte a mensagem com o
   nome do host (`hosts[0].name`), o nome do problema (`name`) e o horário (`clock`, convertido para Brasília).
5. **Se o Zabbix não responder** por mais de 5 minutos seguidos (seção 4.1), mande um aviso próprio sobre isso.
6. **Não repetir.** Problema que continua aberto não gera aviso novo a cada minuto: só o começo e o fim. Se quiser
   lembrete, faça um por dia ("continua fora do ar há 1 dia"), sem repetir a cada consulta.

### Exemplo de mensagem

```
🔴 Alta · Metabase fora do ar
Produto: Metabase · VPS 77
Desde: 01/12/2026 15:25
Painel: http://187.77.56.125:6710/zabbix.php?action=dashboard.view&dashboardid=402
```

```
✅ Resolvido · Muitos erros nos logs: Evolution 2D
Durou 47 min (02/12/2026 15:30 → 16:17)
```

---

## 6. Exemplo completo em Python (só biblioteca padrão)

Roda dentro da VPS 187 (`ZABBIX_URL=http://127.0.0.1:8080/api_jsonrpc.php`) ou de fora. O token vem de variável de
ambiente, nunca do código. A função `mandar()` é onde entra o seu canal: WhatsApp, e-mail, Teams.

```python
import json, os, time, urllib.request
from datetime import datetime, timezone, timedelta

URL = os.environ.get("ZABBIX_URL", "http://127.0.0.1:8080/api_jsonrpc.php")
TOKEN = os.environ["ZABBIX_TOKEN_AVISOS"]          # token do usuário só leitura "avisos"
GRAVIDADE_MIN = 3                                   # Média ou pior
ESPERA = 120                                        # segundos antes de avisar um começo
NOMES = ["Não classificada", "Informação", "Atenção", "Média", "Alta", "Desastre"]
BRT = timezone(timedelta(hours=-3))

def zbx(metodo, params):
    corpo = json.dumps({"jsonrpc": "2.0", "method": metodo, "params": params, "id": 1}).encode()
    req = urllib.request.Request(URL, corpo, {"Content-Type": "application/json-rpc",
                                              "Authorization": f"Bearer {TOKEN}"})
    with urllib.request.urlopen(req, timeout=30) as r:
        resp = json.load(r)
    if "error" in resp:
        raise RuntimeError(resp["error"].get("data") or resp["error"]["message"])
    return resp["result"]

def hora(clock):
    return datetime.fromtimestamp(int(clock), BRT).strftime("%d/%m/%Y %H:%M")

def mandar(texto):
    print(texto)                                     # troque pelo envio real

# 1. Ao ligar: o que já está aberto conta como "já avisado"
abertos = {p["objectid"]: p for p in zbx("problem.get", {"recent": False, "output": "extend"})}
ultimo = max([int(p["eventid"]) for p in abertos.values()] or [0])
pendentes = {}                                       # objectid -> evento de começo esperando ESPERA

while True:
    try:
        eventos = zbx("event.get", {
            "source": 0, "object": 0, "eventid_from": str(ultimo + 1),
            "output": ["eventid", "clock", "name", "severity", "value", "objectid", "suppressed"],
            "selectHosts": ["name"], "selectTags": "extend",
            "sortfield": ["eventid"], "sortorder": "ASC"})
    except Exception as e:
        mandar(f"⚠️ Não consegui falar com o Zabbix: {e}")
        time.sleep(60); continue

    for ev in eventos:
        ultimo = max(ultimo, int(ev["eventid"]))
        if ev["suppressed"] == "1" or int(ev["severity"]) < GRAVIDADE_MIN and ev["value"] == "1":
            continue
        obj = ev["objectid"]
        if ev["value"] == "1":                       # começou: espera antes de avisar
            pendentes[obj] = ev
        elif obj in pendentes:                       # resolveu antes de avisar: ninguém fica sabendo
            del pendentes[obj]
        elif obj in abertos:                         # resolveu um que foi avisado
            ini = abertos.pop(obj)
            minutos = (int(ev["clock"]) - int(ini["clock"])) // 60
            mandar(f"✅ Resolvido · {ini['name']}\nDurou {minutos} min ({hora(ini['clock'])} → {hora(ev['clock'])})")

    agora = time.time()
    for obj, ev in list(pendentes.items()):
        if agora - int(ev["clock"]) >= ESPERA:
            produto = ev["hosts"][0]["name"] if ev.get("hosts") else "?"
            mandar(f"🔴 {NOMES[int(ev['severity'])]} · {ev['name']}\nProduto: {produto}\nDesde: {hora(ev['clock'])}")
            abertos[obj] = pendentes.pop(obj)

    time.sleep(60)
```

Limites deste exemplo:

- **Ele guarda o estado só na memória.** Se o processo reiniciar, recomeça pelo passo 1 e não reavisa o que já estava
  aberto. Para não perder os "resolvidos" de quem estava aberto antes de reiniciar, salve `abertos` e `ultimo` num
  arquivo ou banco.
- **Ele não sabe para quem mandar.** A escolha do destinatário pela etiqueta `projeto` fica na função `mandar()`.

### Teste rápido pelo terminal

```sh
curl -s -X POST "$ZABBIX_URL" -H 'Content-Type: application/json-rpc' \
  -H "Authorization: Bearer $ZABBIX_TOKEN_AVISOS" \
  -d '{"jsonrpc":"2.0","method":"problem.get","params":{"recent":false,"output":["eventid","name","severity","clock"]},"id":1}'
```

---

## 7. Alertas que existem hoje e devem virar aviso

| Alerta | Gravidade | Host | O que significa |
|---|---|---|---|
| `<Produto> fora do ar` | Alta (4) | `2d-<produto>` | A sonda do site falhou (não respondeu, código errado ou texto obrigatório ausente) |
| `Banco DW (77) fora do alcance da VPS 187` | Alta (4) | `vps-187` | A 187 não conecta no banco DW há 4 minutos |
| `Muitos erros nos logs: <produto>` | Média (3) | `2d-<produto>` | 10 ou mais linhas de erro em 30 minutos |
| `Coletor de logs parado: <produto>` | Média (3) | `vps-187` / `vps-77` | O coletor daquele produto parou de rodar (o monitoramento dele está cego) |
| `Container parado: <container>` | varia | `vps-187` / `vps-77` | Um container de produto parou |
| `Memória alta: ...` | varia | `vps-187` | Um container passou do limite de memória |
| Alertas dos modelos oficiais (Linux, Docker, PostgreSQL) | 1 a 4 | VPS e bancos | CPU, disco, memória da máquina, banco sem conexão |

---

## 8. Jeito B: o Zabbix avisa sozinho (webhook)

Em vez de perguntar a cada minuto, o Zabbix chama o seu sistema na hora. É preciso configurar no Zabbix, com login de
admin:

1. **Alertas → Tipos de mídia → Criar tipo de mídia → Webhook.** Parâmetros, por exemplo:
   - `evento` = `{EVENT.ID}`;
   - `valor` = `{EVENT.VALUE}` (1 começou, 0 resolveu);
   - `nome` = `{EVENT.NAME}`;
   - `gravidade` = `{EVENT.NSEVERITY}`;
   - `produto` = `{HOST.NAME}`;
   - `etiquetas` = `{EVENT.TAGSJSON}`;
   - `url` = o endereço do seu sistema.

   O script do webhook (JavaScript) faz um `POST` com esses campos para o seu endereço.
2. **Usuários → Usuários → (usuário de avisos) → Mídia:** adicionar esse tipo de mídia.
3. **Alertas → Ações → Ações de gatilho → Criar ação:**
   - condição: gravidade ≥ Média;
   - operação: mandar mensagem para o usuário de avisos;
   - marcar também a "operação de recuperação", para o "resolvido".

| | Jeito A (perguntar) | Jeito B (webhook) |
|---|---|---|
| Tempo até o aviso | até 1 min (+ espera de 2 min sugerida) | imediato (dá para pôr espera na ação) |
| Configuração no Zabbix | nenhuma (só um usuário só leitura) | tipo de mídia, mídia do usuário e ação |
| Se o seu sistema cair | ao voltar, recupera pelo `eventid` guardado | os avisos do período se perdem (o Zabbix tenta algumas vezes e desiste) |
| Precisa de endereço público | não | sim: o Zabbix precisa alcançar o seu sistema |

Recomendação: começar pelo **jeito A**. Ele é mais simples, não mexe no Zabbix e não perde aviso se o sistema cair.
Passar para o B só se o atraso de até 1 minuto incomodar.
