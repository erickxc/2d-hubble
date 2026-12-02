# Observabilidade 2D: situação e pendências (24/11/2026)

O que foi feito no Zabbix da VPS 187 e o que falta, ponto por ponto, com quem faz e como conferir.
Zabbix: `http://187.77.56.125:6710` (dentro da VPS: `http://127.0.0.1:8080`). Repositório: `github.com/erickxc/observabilidade-2d`.

**Atualização de 02/12/2026:** os pontos 4, 5, 8, 9 e 10 viraram passo a passo pronto para os admins:
[ADMIN-VPS187.md](ADMIN-VPS187.md) (coletores, métricas da máquina, bancos, Docker, gatilhos, sondas) e
[ADMIN-VPS77.md](ADMIN-VPS77.md) (agente, firewall, banco DW, coletores, gatilhos). Baixar XML e Virada saem do
monitoramento; o Evolution entra só com logs.

Resumo:

| # | Ponto | Situação | Quem |
|---|---|---|---|
| 1 | Painéis Observabilidade 2D, Performance VPS 2D e 2D Apura | Prontos | — |
| 2 | Painel 2D Lens (401) no estilo novo | Script pronto; falta permissão | Admin do Zabbix |
| 3 | Acesso ao repositório (privado) | Falta | Dono do repositório (erickxc) |
| 4 | Coletores (um por produto, inclusive o novo do Lens) | Passo a passo pronto (ADMIN-VPS187, ADMIN-VPS77) | Admins das VPS 187 e 77 |
| 5 | Gatilhos (container parado, memória) e "OK" do cartão Situação | Coletor parado, erros nos logs e DW no passo a passo; container parado, memória e "OK" faltam | Admin do Zabbix |
| 6 | HTTPS do Zabbix e fechar a porta 6710 | Falta DNS e certificado | Admin da VPS 187 |
| 7 | Documentação da API do Apura aberta na porta 6101 | Falta | Time do Apura / admin da VPS |
| 8 | Sondas conferem só o código HTTP | Texto exigido por host no ADMIN-VPS187 (Metabase pendente) | Admin da VPS 187 |
| 9 | Desligar o coletor antigo do Lens | No ADMIN-VPS187, passo 2 | Admin da VPS 187 |
| 10 | VPS 77 (Price, MinIO, Metabase, Raptor…) | Passo a passo pronto (ADMIN-VPS77) | Admin da VPS 77 (passo 2.2 na 187) |
| 11 | Reaplicar painéis, publicar o 2D Lens e trocar o endereço do Zabbix | Depois do 2, 4 e 6 | Erick |
| 12 | Limpeza no repositório do Lens (coletor antigo, montar-painel, compose do Zabbix, docs) | Depois do 4 | Erick |
| 13 | Senha do MinIO e secret_key do Flask no repositório da Price | Avisar | Time da Price |
| 14 | Métricas próprias do Apura (fila do worker, tarefas) | Próxima etapa | Time do Apura |

---

## 1. Painéis prontos

| Painel | Id | O que mostra |
|---|---|---|
| **Observabilidade 2D** | 403 | Aba Todos + uma aba por produto (2D Hub, Alcance, Apura, Baixar XML, Harmonização, Lens, Opti Web, Pregão): situação do site, tempo agora e pico, falhas da sonda no período, certificado; CPU, memória e falta de memória de cada container; gráficos; tabela Logs; ocorrências |
| **Performance VPS 2D** | 404 | Capacidade da VPS 187 (CPU, carga, memória, disco, containers parados, memória e CPU por produto empilhadas) e saúde do próprio Zabbix (fila, caches, valores por segundo, processos) |
| **2D Apura** | 405 | Tempo real do backend (sonda da API), memória no início do período × agora (vazamento), CPU do worker × tempo do backend, healthcheck, logs |

Montados por `painel-observabilidade.ps1`, `painel-capacidade.ps1` e `painel-apura.ps1` (partes comuns em `comum.ps1`).
Os painéis usam o token do usuário `2d.equipe`, que lê tudo e só grava painéis.

**Conferir:** abrir `http://187.77.56.125:6710/zabbix.php?action=dashboard.view&dashboardid=403` (e 404, 405).

## 2. Painel 2D Lens (401)

`painel-lens.ps1` refaz o 401 no estilo novo, só com o que é do Lens: aba **Experiência** (APDEX, requisições,
atualização dos dados, tempo de cada tela, APDEX por módulo, tempo de cada cálculo) e aba **Uso** (visitas, deploy,
acessos, cliques, último acesso, logs de requisição), com filtro de Cliente. Saúde, front e container do Lens já estão
no Observabilidade 2D.

**Bloqueio:** o 401 pertence ao Admin; o Zabbix recusa a gravação com o usuário `2d.equipe`
("No permissions to referred object").

**O que fazer (uma das duas):**
- **a)** No Zabbix, como Admin: abrir o painel 2D Lens → **Editar painel** → **Compartilhamento** → incluir o usuário
  `2d.equipe` com **Leitura e escrita**. Depois, quem tem o token roda `painel-lens.ps1 -Aplicar`.
- **b)** Apagar o 401 (como Admin) e rodar `painel-lens.ps1 -Aplicar`, que cria um painel novo "2D Lens".

**Conferir:** o painel 2D Lens com as abas Experiência e Uso.

## 3. Acesso ao repositório

O repositório é privado. Quem vai clonar na VPS precisa ser colaborador:
GitHub → `erickxc/observabilidade-2d` → Settings → Collaborators → Add people. Na VPS, o `git clone` pede o usuário e
um token pessoal do GitHub (ou use uma deploy key de leitura).

## 4. Coletores (um por produto)

> 02/12/2026: substituído pelo passo 2 e 3 do [ADMIN-VPS187.md](ADMIN-VPS187.md) e pelo passo 5 do
> [ADMIN-VPS77.md](ADMIN-VPS77.md). Sem `baixar-xml`; com `evolution` (`*/30`), `harmonizacao` a `*/5` e os 8 produtos
> da 77. O texto abaixo é o de 24/11.

Hoje a tabela **Logs** de cada aba só tem os erros da sonda (e, no Lens, as requisições), e as métricas do Lens vêm do
coletor antigo (`coletor-logs-docker.py`, repositório do Lens). O `coletor.py` deste repositório tem um coletor por
produto (lens, apura, pregao, baixar-xml, hub, alcance, harmonizacao, opti-web), cada um com a sua frequência no cron,
e o do Lens substitui o antigo com a mesma regra de métricas. Passo a passo completo no
[ADMIN-VPS187.md](ADMIN-VPS187.md); em resumo:

1. `git clone` em `/PRODUCAO/observabilidade-2d` e `python3 coletor.py --teste` (imprime ok).
2. Apagar do cron a linha do `coletor-logs-docker.py` (o novo continua de onde ele parou, sem reenviar).
3. Rodar cada produto na mão duas vezes (a primeira cria os itens) e conferir código 0.
4. Colocar as 8 linhas no cron (frequências no README).

**Conferir:** no Zabbix, host `vps-187`, itens `app.log[...]` e `app.log.rodada[...]` recebendo valores; no painel
2D Lens, o APDEX continua chegando. Depois, quem tem o token roda `painel-observabilidade.ps1 -Aplicar` e
`painel-apura.ps1 -Aplicar` para as colunas de log aparecerem.

## 5. Gatilhos e o "OK" do cartão Situação

O usuário `2d.equipe` não tem escrita nos hosts; isto é com o Admin do Zabbix.

> 02/12/2026: coletor parado (com os prazos novos), "Muitos erros nos logs" e o gatilho do DW estão no passo 8 do
> [ADMIN-VPS187.md](ADMIN-VPS187.md) e no passo 6 do [ADMIN-VPS77.md](ADMIN-VPS77.md); os gatilhos de baixar-xml e
> virada são apagados. Container parado, memória e o "OK" do cartão continuam como abaixo.

- **Container parado:** o template do Docker só avisa parada com código de erro. Parada limpa ou container removido
  passa em silêncio (ex.: o `pregao-watcher` não tem página; se parar, nada avisa). Um gatilho por container, no host
  `vps-187`, gravidade Alta:
  `last(/vps-187/docker.container_info.state.running["/<container>"])=0 or nodata(/vps-187/docker.container_info.state.running["/<container>"],10m)=1`
  (Nenhum `painel-*.ps1` cria gatilhos, nem com `-Aplicar`: todos são criados pela tela ou pela API, por quem tem
  escrita nos hosts.)
- **Coletor parado:** um por produto, gravidade Média, com 3x a frequência do cron: `nodata(/vps-187/app.log.rodada["lens"],6m)=1`; apura e pregao 15m; baixar-xml 45m; hub, alcance, harmonizacao e opti-web 90m.
- **Memória:** `apura-worker` chegou a 10,4 GB e `opti-web` a 9,7 GB, numa VPS de 31 GB. Sugestão, gravidade Média:
  `last(/vps-187/docker.container_stats.memory.usage_total["/apura-worker"])>8G` (e o mesmo para `opti-web`).
- **"OK" do cartão Situação:** o cartão fica vermelho quando o site cai, mas o texto continua "OK". Um mapa de valores
  `200 → OK` (e o resto → `Fora`) nos itens `site.codigo` resolve.

**Conferir:** Data collection → Hosts → `vps-187` → Triggers, busca por "parado".

## 6. HTTPS do Zabbix

O painel do Zabbix está aberto em HTTP puro na porta 6710: senha e token passam sem criptografia. O site Nginx de
`monitor.plataforma2d.com.br` já existe (commit `9b1b07c` do Lens); faltam o registro DNS apontando para
`187.77.56.125` e o `certbot --nginx -d monitor.plataforma2d.com.br`. Depois, fechar a 6710 para fora da VPS e avisar
para trocar o endereço nos scripts (`comum.ps1`, variável `$zabbix`).

**Conferir:** `https://monitor.plataforma2d.com.br` abre com cadeado; `http://187.77.56.125:6710` não responde de fora.

## 7. API do Apura aberta na porta 6101

`http://187.77.56.125:6101/docs` e `/openapi.json` mostram a documentação completa da API do Apura (140 rotas) para
qualquer um, sem login, direto pelo IP (pelo domínio não aparece). Fechar a porta 6101 para fora da VPS (publicar só em
`127.0.0.1` no compose do Apura, ou firewall) ou desligar o `/docs` em produção. **Atenção:** a sonda "Apura · API" do
Zabbix chama `http://187.77.56.125:6101/api/health`; se a porta fechar, trocar a macro `{$URL}` do host `2d-apura-api`
para o endereço interno (ex.: `http://127.0.0.1:6101/api/health` não serve, o Zabbix roda em container: usar o nome do
container ou o IP da rede Docker).

**Conferir:** de fora da VPS, `curl -s -o /dev/null -w '%{http_code}' http://187.77.56.125:6101/docs` não dá 200.

## 8. Sondas conferem só o código HTTP

Nenhum cenário web exige um texto na página: uma página de erro que responda 200 passa como "no ar". Melhoria: em cada
cenário (Data collection → Hosts → Web), no passo, preencher **Required string** com um texto que só existe na página
certa (ex.: o título do produto).

> 02/12/2026: o texto de cada host foi levantado e está no passo 9 do [ADMIN-VPS187.md](ADMIN-VPS187.md). Fica
> pendente o `2d-metabase` (não respondeu no levantamento); os hosts sem corpo útil seguem só com o código HTTP.

## 9. Coletor antigo do Lens

Com o `coletor.py lens` no cron, o `coletor-logs-docker.py` (repositório do Lens) sai de uso: apagar a linha dele do
cron. Os dois não devem rodar juntos (as métricas do Lens seriam enviadas em dobro).

## 10. VPS 77

Price, MinIO, Metabase, Raptor, 578, Controle DARJ v2, Book Tevah e 2D Acessos rodam na VPS 77 e hoje só têm a sonda do
site. Próxima etapa: instalar o agente 2 do Zabbix com o plugin Docker na 77 (apontando para o Zabbix da 187) e, se
fizer sentido, o coletor de logs. Será planejada à parte.

> 02/12/2026: planejada. [ADMIN-VPS77.md](ADMIN-VPS77.md): agente 2 nativo com plugins Docker e PostgreSQL, portas
> 10050/10051 liberadas só entre as duas VPS, host `vps-77`, banco DW em `pg-dw`, coletor dos 8 produtos e gatilhos.

## 11. Do lado do Erick, depois do retorno da VPS

- Com os itens de log criados (ponto 4): `painel-observabilidade.ps1 -Aplicar` e `painel-apura.ps1 -Aplicar`, para as
  colunas de log de cada container aparecerem na tabela Logs.
- Com a permissão no 401 (ponto 2): `painel-lens.ps1 -Aplicar`.
- Com o HTTPS no ar (ponto 6): trocar `$zabbix` no `comum.ps1` para `https://monitor.plataforma2d.com.br/api_jsonrpc.php`
  e só então pedir para fechar a porta 6710.

## 12. Limpeza no repositório do Lens

Ainda moram no repositório do Lens (`monitoramento/` e `docs/`): o `coletor-logs-docker.py` (substituído pelo
`coletor.py lens`), o `montar-painel.ps1` e o `coletor-logs-vercel.ps1` (substituídos pelos painéis deste
repositório), o `docker-compose.yml` do Zabbix, o `zabbix-hosts.yaml`, a `marca/` do tema e os docs
`MONITORAMENTO.md`, `INDICADORES-MONITORAMENTO.md` e `ZABBIX-IDEIAS.md`. Vêm para cá **depois** que o coletor novo
estiver no cron: hoje o Zabbix e o coletor antigo rodam a partir de `/PRODUCAO/2d-lens/monitoramento` na VPS, e tirar
esses arquivos antes quebraria o próximo `git pull` do Lens lá. O compose do Zabbix também precisa mudar de pasta na
VPS (com o nome do projeto Docker mantido, para não recriar os containers do Zabbix).

## 13. Price: segredos no repositório

No repositório da Price (`github.com/Yanngc32/Price-2D`), o `docker-compose.yml` tem a senha do MinIO e o `app.py`
tem a `secret_key` do Flask fixa. Avisar o time da Price para mover para variáveis de ambiente e trocar a senha do MinIO.

## 14. Métricas próprias do Apura

A API do Apura não expõe nada parecido com o Lens: `/api/health`, `/api/status` e `/api/metrics` pedem login e a
única rota de números é `/api/stats` (também com login). Para ter fila do worker, tarefas por hora e tempo por rota: o
time do Apura escrever uma linha de métrica por requisição ou tarefa (como o Lens, `server/src/monitoramento.js`) e
ganhar uma regra própria no `coletor.py`, ou uma sonda do Zabbix com um usuário de teste chamando `/api/stats`.
