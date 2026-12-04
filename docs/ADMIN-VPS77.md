# VPS 77: instalar o 2D HUBBLE (agente do Zabbix, banco DW e coletores)

Guia do admin da VPS 77. Versão de 02/12/2026. Substitui o passo a passo manual anterior.

**Resumo para o admin:** tudo o que dava para fazer pelo site e pela API do Zabbix já foi feito pelo Erick. Na VPS, o
trabalho é rodar **um script**, em duas etapas:

1. **Conferência** (`--conferir`): só olha a máquina e não altera nada.
2. **Instalação**: só depois da conferência sem problemas.

No fim, mande ao Erick o bloco "RELATÓRIO" que o script imprime.

> **Atualização de 04/12/2026: 3 coletores novos na 77.** Se a 77 já foi instalada, basta rodar o script de novo,
> nas mesmas duas etapas (`--conferir` e depois a instalação). Ele baixa a versão nova do repositório e passa o cron
> de 8 para 11 coletores:
>
> - **harmonizacao**: lê o container `harmonizacao-web` **desta máquina** e mede o uso. O site público
>   (harmonizacao.plataforma2d.com.br) aponta para a 77, e até hoje o uso era lido da cópia da 187, por isso aparecia
>   zerado;
> - **opti-77**: erros do OptiMarco que roda aqui (`opti_web-flask-app-1`, `opti_web-watchdog-etl-opti-1`,
>   `importar_gaxweb_opti`, `watch_raptor_opti`). O site optimarco.plataforma2d.com.br aponta para a 77;
> - **alcance-77**: erros do container `alcance`.
>
> O coletor do Raptor passa a ler só `raptor` e `file_server_raptor` (antes pegava também o `watch_raptor_opti`, que é
> do Opti). O resto do script faz o mesmo de antes: a senha do usuário `zbx_monitor` é trocada e regravada no Zabbix,
> sem efeito para os produtos. Fazer **no mesmo dia** que a 187 (ver [ADMIN-VPS187.md](ADMIN-VPS187.md)): enquanto
> só uma das duas estiver atualizada, o uso da Harmonização pode oscilar no painel.

Não depende da VPS 187: pode ser feito antes, depois ou ao mesmo tempo que o [ADMIN-VPS187.md](ADMIN-VPS187.md).
**Nada muda na 187.**

---

## 1. Antes de rodar: validar o script

O script mexe em produção: instala um pacote, cria um usuário no banco DW e mexe no cron. Por isso, antes de instalar,
**peça a validação** ao seu Claude Code (ou faça você mesmo):

1. **Ler os arquivos.** São estes:
   - `vps/instalar-77.sh`: o script;
   - `vps/ajudante.py`: as partes em Python, como a API do Zabbix;
   - este documento.
2. **Conferir o que o script faz.** Ele faz só o que está na seção 3 abaixo:
   - não toca em container de produto;
   - no banco DW, só cria o usuário de monitoramento e não roda nenhuma outra consulta;
   - não altera a configuração do PostgreSQL;
   - não liga o firewall nem instala `iptables-persistent`, que no Ubuntu remove o `ufw`;
   - nenhuma senha nem token aparece na tela ou no registro.
3. **Baixar o repositório e rodar a conferência**, que não altera nada:

   ```sh
   [ -d /PRODUCAO/2d-hubble ] || git clone https://github.com/erickxc/2d-hubble.git /PRODUCAO/2d-hubble
   cd /PRODUCAO/2d-hubble && git pull --ff-only
   bash vps/instalar-77.sh --conferir
   ```

   A última parte da saída é a "CONFERÊNCIA":
   - **"77 pronta: pode rodar a instalação":** siga para a seção 2.
   - **Lista "Resolver antes de instalar":** **não instale**. Mande a lista ao Erick.

   **Acesso ao GitHub.** O repositório é público desde 02/12/2026: o clone e o `git pull` não pedem login. Ele não tem
   senha nem token (foi conferido antes de abrir); os tokens ficam só nos arquivos das VPS e do PC do Erick.
4. **Se a leitura achar algo errado ou arriscado, não rode.** Mande o trecho e o motivo ao Erick.

O repositório tem um teste dos dois scripts com tudo simulado (`bash vps/teste.sh`). Ele não toca na VPS. O Erick já
rodou: 21 de 21 conferências ok.

## 2. Instalar

```sh
cd /PRODUCAO/2d-hubble && bash vps/instalar-77.sh
```

Leva de 3 a 8 minutos: instalação do pacote, 1 minuto entre as duas voltas dos coletores e até 4 minutos esperando o
Zabbix. Rode como root. Tudo o que aparece na tela fica também em `/PRODUCAO/2d-lens-monitor/instalar-77-<data>.log`.

**Token da API.** O coletor usa o mesmo token do coletor da 187. O script tenta copiar por SSH
(`root@187.77.56.125:/PRODUCAO/2d-lens-monitor/zabbix-token.txt`). Se não houver SSH da 77 para a 187, ele **pede para
colar** o token uma vez. Para colar:

1. pegue o conteúdo desse arquivo na 187 (`cat /PRODUCAO/2d-lens-monitor/zabbix-token.txt` lá);
2. cole quando o script pedir. Nada aparece na tela enquanto você cola.

O token fica só em `/PRODUCAO/2d-lens-monitor/zabbix-token.txt`, com permissão 600.

No fim aparece:

```
================ RELATÓRIO (mande ao Erick) ================
77 ok
containers sem produto: ...
```

ou a lista do que não deu certo. Mande o bloco inteiro ao Erick. A linha "containers sem produto" lista os containers da
77 que nenhum produto pegou; o Erick decide a que produto cada um pertence.

Pode rodar de novo quantas vezes precisar. O que já está certo fica como está. A senha do usuário de monitoramento do DW
é trocada e regravada no Zabbix: isso é esperado.

## 3. O que o script faz, passo a passo

### Passo 1. Repositório

Atualiza o código com `git pull --ff-only`, confere se o Python é 3.8 ou maior e roda o teste do coletor, que usa um
Zabbix simulado e não envia nada. Se algo falhar, **para** antes de mexer em qualquer coisa.

### Passo 2. Token da API

Copia da 187 por SSH ou pede para colar (ver acima). Depois confere que a API do Zabbix
(`http://187.77.56.125:6710`) aceita o token. Sem token aceito, o script **para**.

### Passo 3. Agente do Zabbix

Instala o `zabbix-agent2` **7.0**, a mesma série do servidor, e o plugin de PostgreSQL. Usa o repositório oficial do
Zabbix e funciona só em Ubuntu e Debian.

A configuração fica em `/etc/zabbix/zabbix_agent2.conf`, com cópia antes em `.antes-hubble`:

| Linha | Valor | Por quê |
|---|---|---|
| `Server` | `187.77.56.125` | Só o Zabbix da 187 pode perguntar; o agente recusa qualquer outro endereço |
| `ServerActive` | comentada | Agente só **passivo**: a 187 pergunta, a 77 nunca abre conexão para a 187. Assim a porta 10051 da 187 continua fechada |
| `Hostname` | `vps-77` | Igual ao nome do host no Zabbix |

O usuário `zabbix` entra no grupo `docker`, para o agente ler os containers. O script confere que o agente está rodando
e que lê o Docker.

**Quando o agente não é instalado:**

- **Já existe o agente antigo** (`zabbix-agent`, sem o 2): o script não instala o agent2 e avisa.
- **Distribuição diferente** de Ubuntu e Debian: também não instala e avisa.

### Passo 4. Firewall

- **ufw ativo:** libera a porta **10050** só para `187.77.56.125`.
- **ufw desligado:** não cria regra e não liga o firewall. O agente já recusa quem não é a 187, pelo `Server=`.

Se a hospedagem tiver firewall próprio no painel da VPS (Hostinger: VPS → Firewall), a regra TCP 10050 vinda de
`187.77.56.125` precisa estar lá também. O passo 7 avisa se a 187 não alcançar o agente.

### Passo 5. Banco DW

- **Onde o banco está.** O script acha o banco pela porta **54320**. Primeiro procura um container que publique essa
  porta; se não houver, procura um PostgreSQL instalado no sistema.
- **Usuário criado.** Cria o usuário `zbx_monitor` com senha gerada na hora (`openssl rand`) e só o papel `pg_monitor`:
  lê estatísticas, **não lê as tabelas de dados** e não altera nada. É a única mudança no DW.
- **Senha.** Vai direto para a macro secreta `{$PG.PASSWORD}` do host `pg-dw`, pela API. Não aparece na tela nem no
  registro.
- **Hosts ativados.** Ativa os hosts `vps-77` e `pg-dw`, que o Erick criou desativados:
  - `vps-77`: templates Linux e Docker, interface `77.37.126.180:10050`;
  - `pg-dw`: template PostgreSQL by Zabbix agent 2, conexão `tcp://localhost:54320`.

### Passo 6. Coletores

Roda os 11 coletores duas vezes, com 1 minuto entre elas: na primeira, os itens novos são criados. Depois troca o bloco
deles no cron, com cópia do cron antigo em `/PRODUCAO/2d-lens-monitor/crontab-antes-<data>.txt`:

| Coletor | Frequência |
|---|---|
| price | a cada 5 min |
| harmonizacao | a cada 5 min (mede uso, como o Pregão) |
| metabase, minio, raptor, p578, darj, book-tevah, acessos, opti-77, alcance-77 | a cada 30 min |

O cron ganha a linha `ZABBIX_URL=http://187.77.56.125:6710/api_jsonrpc.php`: os coletores da 77 enviam ao Zabbix da 187.
As outras linhas do cron ficam iguais.

### Passo 7. Conferência

Espera até 4 minutos por cada uma destas duas coisas:

- a 187 alcançar o agente (o ícone ZBX do `vps-77` fica verde);
- o Ping do banco DW (`pg-dw`) dar 1.

O que não acontecer vai para o relatório, com o motivo dado pelo Zabbix.

## 4. Já feito pelo Erick pela API (02/12/2026): não refazer

- Hosts `vps-77` e `pg-dw` cadastrados, desativados, com templates e macros de conexão.
- Alertas "Muitos erros nos logs" dos 8 produtos da 77; em 04/12, também do OptiMarco (2d-optimarco) e do Alcance da 77 (2d-alcance-77). O da Harmonização (2d-harmonizacao) já existia.
- Descoberta de imagens do Docker desligada no template, para não criar itens "não suportado".
- **Depois do seu relatório**, o Erick cria os alertas "Coletor de logs parado" da 77 (eles dependem dos itens que a
  primeira rodada cria) e refaz o painel.

## 5. Se precisar desfazer

| O quê | Como |
|---|---|
| Cron | `crontab /PRODUCAO/2d-lens-monitor/crontab-antes-<data>.txt` |
| Agente | `systemctl disable --now zabbix-agent2`. Antes, desativar `vps-77` e `pg-dw` no Zabbix, senão eles alertam |
| Configuração do agente | `cp /etc/zabbix/zabbix_agent2.conf.antes-hubble /etc/zabbix/zabbix_agent2.conf` |
| Usuário do DW | `DROP ROLE zbx_monitor;` no DW |
| Firewall | `ufw delete allow from 187.77.56.125 to any port 10050 proto tcp` |

## 6. Não tocar

- **Containers de produto e o banco DW**: não parar, não reiniciar, não recriar.
- **Configuração do PostgreSQL** (`postgresql.conf`, `pg_hba.conf`): não alterar. Se o Ping do banco reclamar de
  `pg_hba.conf`, só reporte.
- **Senhas e token**: nunca no relatório.
