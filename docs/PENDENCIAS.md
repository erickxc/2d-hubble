# 2D HUBBLE: situação e pendências (atualizado em 02/12/2026)

O que foi feito no Zabbix da VPS 187 e o que falta, ponto por ponto, com quem faz e como conferir.
Zabbix: `http://187.77.56.125:6710` (dentro da VPS: `http://127.0.0.1:8080`). Repositório: `github.com/erickxc/2d-hubble`.

## Situação em 02/12/2026 (revisão antes de mandar aos admins)

**Feito pelo Erick, pela API do Zabbix.** Já está no ar e foi conferido:

- **Painel 2D HUBBLE** (402) em 4 abas: Agora, Produtos, Clientes e Servidores. Ele junta os painéis antigos 2D Apura,
  2D Lens e Performance VPS 2D. Na aba Produtos, clicar num produto troca o detalhe e a logo.
- **Alertas criados:**
  - "Banco DW (77) fora do alcance da VPS 187" (Alta);
  - "Muitos erros nos logs" nos 16 produtos (Média).
- **CPU e memória por produto:** itens `produto.cpu` e `produto.memoria` nos 8 produtos da 187, já calculando.
- **Hosts `vps-77` e `pg-dw`** cadastrados desativados.
  - O `vps-77` usa os templates Linux e Docker, com agente passivo. Assim a porta 10051 da 187 não precisa ser
    publicada, e os itens do template 2D · VPS não precisam ser apagados.
- **Memória e CPU por produto do próprio Zabbix** (aba Servidores): o nome dos containers estava errado
  (`zabbix-2d-lens-*`); corrigido para `zabbix-2d-*`.

**Revisão dos passos a passo.** Mudanças feitas antes de mandar aos admins:

- **Risco de criar um segundo Zabbix.** Os comandos de `docker compose` não informavam o projeto. Rodados na pasta do
  Lens, criariam um Zabbix novo e vazio. Agora o `vps/instalar-187.sh` usa `-p` e `-f` lidos do próprio container.
- **Template Linux no `vps-187`.** A versão anterior mandava apagar CPU, carga e memória do template 2D · VPS para
  vincular o Linux ao `vps-187`. Isso perderia o histórico e quebraria os painéis. Não é mais necessário: o host
  `Zabbix server` já tem o Linux, pelo mesmo agente. Os discos e a rede dele foram ajustados pela API.
- **`iptables-persistent`.** Saiu dos dois documentos: no Ubuntu, instalar esse pacote desinstala o `ufw`. A porta
  10051 da 187 não é mais aberta.
- **Valor com barra vertical.** O filtro de containers do Docker estava numa tabela, escrito com `\|`. Copiado como
  estava, viraria um filtro errado. Foi para um bloco de código.
- **Alertas de coletor parado.** Saíram das mãos dos admins: o Erick cria com `zabbix-alertas-e-hosts.ps1 -Aplicar`
  depois do relatório. O script cria os que faltam (Evolution e os 8 da 77) e corrige o prazo da Harmonização para
  15 min.
- **Logo do HUBBLE no login.** Entra no mesmo passo da recriação do agente (passo 5 do `vps/instalar-187.sh`). O web é
  recriado com o projeto certo.

**Segunda rodada (02/12, "o admin só faz o mínimo"):**

- **Feito pela API.** Tudo o que era tela do Zabbix no passo a passo foi feito pelo `zabbix-alertas-e-hosts.ps1`:
  - hosts `pg-2d-hub` e `pg-zabbix`, desativados;
  - discos e rede do `Zabbix server`;
  - 142 itens de imagem apagados e a descoberta de imagens desligada;
  - Baixar XML e Virada fora da descoberta, os alertas deles apagados e o host desativado;
  - texto obrigatório em 20 sondas: 19 passam; o Metabase está fora do ar.
- **Na VPS, um script por máquina.** Cada script roda primeiro com `--conferir`, que não altera nada:
  - `vps/instalar-187.sh`: repositório, cron, coletores, usuário nos bancos, arquivo extra do compose (pid, rede e
    logo do login), senha no Zabbix e conferência do Ping;
  - `vps/instalar-77.sh`: agente, ufw, usuário no DW, ativar os hosts, coletores e cron.
- **O compose do Lens não é mais editado.** Os ajustes do Zabbix vão num arquivo extra (`docker-compose.override.yml`)
  que o Docker junta ao original.
- **Teste sem VPS.** `vps/teste.sh` testa os dois scripts com tudo simulado: 21 de 21 conferências ok.

**Falta, por ordem:**

1. **Admin da 187:** validar e rodar `vps/instalar-187.sh` ([ADMIN-VPS187.md](ADMIN-VPS187.md)).
2. **Admin da 77:** validar e rodar `vps/instalar-77.sh` ([ADMIN-VPS77.md](ADMIN-VPS77.md)). Não depende do 1; pode ser
   em paralelo.
3. **Erick, depois dos relatórios:**
   - rodar `zabbix-alertas-e-hosts.ps1 -Aplicar` e depois `painel-observabilidade.ps1 -Aplicar`;
   - conferir no painel: erros, uso, VPS 77 e o login com a logo;
   - copiar uma linha `sem produto` da 77 para o `coletor.py`, se algum container ficou sem dono.
4. **Erick, depois da revisão:** apagar os painéis antigos 403, 404 e 405 (com cópia antes).

**Observações da revisão (sem ação imediata):**

- **Alertas duplicados na 187.** A máquina tem alertas de CPU e memória duas vezes: os do 2D · VPS (no `vps-187`) e
  os do Linux (no `Zabbix server`). Se incomodar, desativar um dos pares.
- **Token sem criptografia.** O token dos coletores da 77 vai pela internet em HTTP até o HTTPS do Zabbix sair
  (ponto 6).
- **Sondas com problema:**
  - a sonda da 2D Acessos API devolve 404 (talvez o endereço da sonda esteja errado);
  - o Metabase está fora desde 01/12 às 15:25.
- **Lens:** reiniciou 15 vezes em 7 dias.
- **Uso por cliente do Lens:** o Lens não grava o cliente no log de acesso (a rota sai como `/api/:empresa/...`).
  Pendente de decisão.

Resumo dos pontos (a numeração é a de 24/11; o detalhe de cada um está abaixo):

| # | Ponto | Situação | Quem |
|---|---|---|---|
| 1 | Painéis | **2D HUBBLE** (402) aplicado; 403, 404 e 405 esperam a revisão para serem apagados | Erick |
| 2 | Painel 2D Lens (401) no estilo novo | Substituído pela aba Clientes do HUBBLE; o 401 virou "2D · Projetos" (do admin) | — |
| 3 | Acesso ao repositório | Público desde 02/12/2026 (as VPS baixam sem login); histórico conferido sem senha nem token | — |
| 4 | Coletores (um por produto) | Passo a passo pronto (ADMIN-VPS187 1–3, ADMIN-VPS77 1 e 5) | Admins das VPS 187 e 77 |
| 5 | Gatilhos | Erros nos logs e DW: feitos. Coletor parado: Erick, depois dos admins. Container parado, memória e "OK" do cartão: faltam | Erick / admin do Zabbix |
| 6 | HTTPS do Zabbix e fechar a porta 6710 | Falta DNS e certificado | Admin da VPS 187 |
| 7 | Documentação da API do Apura aberta na porta 6101 | Falta | Time do Apura / admin da VPS |
| 8 | Sondas conferem só o código HTTP | Feito pela API em 02/12: texto exigido em 20 sites; Metabase pendente (fora do ar) | — |
| 9 | Desligar o coletor antigo do Lens | O `vps/instalar-187.sh` tira do cron, se ainda estiver lá (passo 2) | Admin da VPS 187 |
| 10 | VPS 77 (Price, MinIO, Metabase, Raptor…) | Passo a passo pronto (ADMIN-VPS77); nada na 187 | Admin da VPS 77 |
| 11 | Reaplicar o painel e trocar o endereço do Zabbix | Depois dos admins e do 6 | Erick |
| 12 | Limpeza no repositório do Lens (coletor antigo, montar-painel, compose do Zabbix, docs) | Depois do 4. A marca já está no 2d-hubble | Erick |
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

> 02/12/2026: o repositório ficou **público** (as VPS não tinham login do GitHub). Antes de abrir, o histórico foi
> varrido: nenhuma senha, token ou chave. Nunca commitar token, senha ou `.env` aqui. O texto abaixo é o de 24/11.

O repositório é privado. Quem vai clonar na VPS precisa ser colaborador:
GitHub → `erickxc/2d-hubble` → Settings → Collaborators → Add people. Na VPS, o `git clone` pede o usuário e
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

1. `git clone` em `/PRODUCAO/2d-hubble` e `python3 coletor.py --teste` (imprime ok).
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
- **Memória:** `apura-worker` chegou a 10,4 GB e `opti-web` a 9,7 GB, numa VPS de 31 GB. Gatilho, gravidade **Aviso**
  (era Média; 03/12/2026: container acima de 8 GB é alerta, não incidente):
  `last(/vps-187/docker.container_stats.memory.usage_total["/apura-worker"])>8G` (e o mesmo para `opti-web`).
  Incidente é a VPS ficar sem memória: 90% em uso há 10 min = Alta, 95% há 5 min = Desastre, na 187 e na 77
  (seção 8 do `zabbix-alertas-e-hosts.ps1`).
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

> 02/12/2026: planejada. [ADMIN-VPS77.md](ADMIN-VPS77.md): agente 2 nativo (passivo) com plugins Docker e PostgreSQL,
> porta 10050 da 77 só para a 187 (nada muda na 187), hosts `vps-77` e `pg-dw` já cadastrados desativados, coletor dos 8
> produtos. Os gatilhos de coletor parado da 77 são criados pelo Erick depois (script).

## 11. Do lado do Erick, depois do retorno da VPS

> 02/12/2026: valem os comandos da seção "Depois dos admins" do [README](../README.md):
> `zabbix-alertas-e-hosts.ps1 -Aplicar` e `painel-observabilidade.ps1 -Aplicar`. O `painel-apura.ps1` e o
> `painel-lens.ps1` não são mais usados (incorporados ao 2D HUBBLE). O texto abaixo é o de 24/11.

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
