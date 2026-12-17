# GeoNetwork SGB/CPRM

Imagens de container do [GeoNetwork](https://geonetwork-opensource.org/) 3.10.x mantidas pelo SGB/CPRM. O GeoNetwork é compilado diretamente do código-fonte e roda sobre Tomcat 8.5 com Java 8. As imagens podem rodar sem root e são preparadas para OpenShift.

Publicadas em [`docker.io/ndscprm/geonetwork`](https://hub.docker.com/r/ndscprm/geonetwork) para `linux/amd64` e `linux/arm64`.

## Imagens

| Imagem | Tags | Conteúdo |
|---|---|---|
| Base | `3.10.2`, `3.10.2-<AAAAMMDD-HHmmss>` | GeoNetwork compilado do código-fonte, sem alterações funcionais |
| INDE | `3.10.2-inde`, `3.10.2-inde-<AAAAMMDD-HHmmss>` | Base + perfis de metadados MGB e correções da [INDE](https://inde.gov.br/) |

A tag sem data aponta sempre para o build mais recente. A tag com data é imutável: use-a em produção.

As imagens são reconstruídas todo mês. Cada build aplica todas as atualizações pendentes do Ubuntu 22.04 (canais `jammy-security` e `jammy-updates`), porque a imagem oficial do Tomcat 8.5 deixou de ser atualizada. O Tomcat (8.5.100), o Java (8u402) e o GeoNetwork não vêm de pacotes do Ubuntu e não mudam com o rebuild. O suporte padrão do Ubuntu 22.04 vai até abril de 2027.

## Início rápido

```bash
docker run --rm -p 8080:8080 ndscprm/geonetwork:3.10.2
```

Acesse <http://localhost:8080/geonetwork>. O usuário inicial é `admin`, com senha `admin`. **Troque a senha no primeiro acesso.**

Nesse modo, o GeoNetwork usa o banco H2 embutido, gravado em `h2/` dentro do diretório de dados. Sem um volume no diretório de dados, o banco se perde quando o container é removido (veja [Diretório de dados](#diretório-de-dados)). O H2 atende avaliação e catálogos pequenos; para produção, prefira PostgreSQL (veja [Banco de dados](#banco-de-dados)).

## Configuração

### Variáveis de ambiente

| Variável | Padrão | Descrição |
|---|---|---|
| `JAVA_OPTS` | `-server -Djava.awt.headless=true -Xms2048m -Xmx2048m -XX:NewRatio=2 -XX:SurvivorRatio=10` | Opções da JVM (veja [Memória da JVM](#memória-da-jvm)) |
| `UMASK` | `0007` | Máscara de permissão dos arquivos criados pelo Tomcat e pelo GeoNetwork. O padrão deixa os arquivos graváveis pelo grupo 0 (veja [Usuário de execução](#usuário-de-execução)) |
| `GEONETWORK_DATA_DIR` | `/srv/geonetwork/data` | Diretório de dados do GeoNetwork |
| `GEONETWORK_LUCENE_DIR` | — | Diretório do índice Lucene. Sem valor, o índice fica dentro do diretório de dados |
| `GEONETWORK_SYNC_SCHEMAS` | `true` | Copia os perfis de metadados da imagem para o diretório de dados a cada início. `false` desliga a cópia (sem diferença entre maiúsculas e minúsculas; qualquer outro valor mantém a cópia ligada) (veja [Perfis de metadados no diretório de dados](#perfis-de-metadados-no-diretório-de-dados)) |
| `GEONETWORK_DB_TYPE` | `h2` | Banco de dados: `h2`, `postgres` ou `postgis` (sem diferença entre maiúsculas e minúsculas) |
| `GEONETWORK_DB_HOST` | `localhost` | Host do PostgreSQL |
| `GEONETWORK_DB_PORT` | `5432` | Porta do PostgreSQL |
| `GEONETWORK_DB_DATABASE` | — | Nome do banco. Obrigatória com `postgres` e `postgis` |
| `GEONETWORK_DB_USERNAME` | — | Usuário do banco |
| `GEONETWORK_DB_PASSWORD` | — | Senha do banco |
| `GEONETWORK_DB_PASSWORD_FILE` | — | Caminho de um arquivo com a senha, por exemplo um Secret montado como volume. Tem precedência sobre `GEONETWORK_DB_PASSWORD` |

As variáveis `GEONETWORK_DB_*` só são usadas quando `GEONETWORK_DB_TYPE` é `postgres` ou `postgis`; com `h2`, são ignoradas.

### Diretório de dados

O diretório de dados guarda os arquivos enviados, as miniaturas, os perfis de metadados, o índice e, com `GEONETWORK_DB_TYPE=h2`, o banco H2 (em `h2/gn.h2.db`). Banco e índice ficam juntos, então um backup do diretório de dados, feito com o container parado, inclui os dois. Para não perdê-los, monte um volume em `/srv/geonetwork/data` (ou no caminho definido em `GEONETWORK_DATA_DIR`):

```bash
docker run -p 8080:8080 -v geonetwork-data:/srv/geonetwork/data ndscprm/geonetwork:3.10.2
```

O volume precisa ser legível e gravável pelo usuário do container (veja [Usuário de execução](#usuário-de-execução)). Se não for, o container encerra ao iniciar com a mensagem `Data Directory not acessible by Geonetwork`. O mesmo vale para `GEONETWORK_LUCENE_DIR`.

#### Perfis de metadados no diretório de dados

O GeoNetwork lê os perfis de metadados (schemas) de `config/schema_plugins`, dentro do diretório de dados. Ele mesmo só copia os perfis da imagem para lá no primeiro início, quando essa pasta ainda não existe. Sem outra providência, um volume criado por uma imagem ficaria para sempre com os perfis daquela imagem: ao trocar a imagem base pela INDE, os perfis MGB não apareceriam, e correções de perfis em builds novos não chegariam ao volume.

Por isso, a cada início, o entrypoint copia os perfis da imagem para o diretório de dados, se a pasta já existir. A cópia leva menos de um segundo e aparece no log como `Schema plugins synced from the image to ...`. Nessa cópia:
- arquivos que existem na imagem são sobrescritos no volume;
- perfis que só existem no volume (enviados pelo console de administração com nome próprio) e arquivos gerados pelo GeoNetwork (regras de schematron compiladas) são mantidos;
- os arquivos ficam graváveis pelo grupo 0, como o resto do volume.

Se algum arquivo não puder ser sobrescrito, o log mostra `WARNING: schema plugins not fully synced` e o GeoNetwork inicia com os perfis que já estavam no volume. A causa comum é um volume com arquivos de outro UID sem permissão de escrita para o grupo, criado por uma versão anterior da imagem ou por uma cópia manual. Corrija com um `chmod -R g=u` no volume, uma vez só.

Não há cópia quando o diretório de dados é o da própria webapp (`/usr/local/tomcat/webapps/geonetwork/WEB-INF/data`).

**Quando usar `GEONETWORK_SYNC_SCHEMAS=false`:** só para manter alterações feitas no volume em perfis que também existem na imagem, como um XSL ou uma tradução editados à mão, ou um perfil da imagem atualizado pelo console de administração. Com a cópia desligada, essas alterações são preservadas, mas as atualizações de perfis trazidas por imagens novas deixam de ser aplicadas, inclusive a troca da imagem base pela INDE. Prefira levar as customizações para a imagem, como a INDE faz com os perfis MGB, ou publicá-las como um perfil com nome próprio.

### Banco de dados

```bash
docker run -p 8080:8080 \
  -v geonetwork-data:/srv/geonetwork/data \
  -e GEONETWORK_DB_TYPE=postgres \
  -e GEONETWORK_DB_HOST=db.exemplo.gov.br \
  -e GEONETWORK_DB_PORT=5432 \
  -e GEONETWORK_DB_DATABASE=geonetwork \
  -e GEONETWORK_DB_USERNAME=geonetwork \
  -e GEONETWORK_DB_PASSWORD=senha \
  ndscprm/geonetwork:3.10.2
```

Use `postgis` em vez de `postgres` se o banco tiver a extensão PostGIS e você quiser que o GeoNetwork guarde as extensões espaciais dos metadados nele.

O banco precisa existir e estar vazio na primeira execução: o GeoNetwork cria as tabelas sozinho.

A configuração do banco não altera nenhum arquivo do container: o GeoNetwork lê as variáveis ao iniciar. Por isso a senha pode ter qualquer caractere, o container pode ser reiniciado com `docker restart` e o sistema de arquivos pode ser somente leitura. A única exceção é a sequência `${`, que o GeoNetwork (Spring) interpreta como referência a outra variável: evite-a nos valores.

Com um valor inválido em `GEONETWORK_DB_TYPE`, ou sem `GEONETWORK_DB_DATABASE`, o container encerra ao iniciar com uma mensagem explicando o problema.

No OpenShift/Kubernetes, a senha pode vir de um Secret:

```yaml
env:
  - name: GEONETWORK_DB_TYPE
    value: postgres
  - name: GEONETWORK_DB_HOST
    value: postgresql
  - name: GEONETWORK_DB_DATABASE
    value: geonetwork
  - name: GEONETWORK_DB_USERNAME
    value: geonetwork
  - name: GEONETWORK_DB_PASSWORD_FILE
    value: /run/secrets/geonetwork-db/password
volumeMounts:
  - name: db-secret
    mountPath: /run/secrets/geonetwork-db
    readOnly: true
volumes:
  - name: db-secret
    secret:
      secretName: geonetwork-db
```

Outra opção é `GEONETWORK_DB_PASSWORD` com `valueFrom.secretKeyRef`.

### Memória da JVM

Por padrão, o `JAVA_OPTS` fixa o heap em 2GB (`-Xms2048m -Xmx2048m`). Para mudar, sobrescreva a variável inteira, mantendo as demais opções. Há duas formas.

**Heap fixo:** o tamanho do heap não depende do container. O limite de memória do container precisa ser maior que o heap, porque a JVM também usa memória fora dele (metaspace, threads, buffers). Uma referência é 1,5 vez o heap: para `-Xmx2048m`, `limits.memory: 3Gi`. Com um limite menor ou igual ao heap, o container é morto por falta de memória (OOMKilled).

```bash
docker run -m 3g -e JAVA_OPTS="-server -Djava.awt.headless=true -Xms2048m -Xmx2048m -XX:NewRatio=2 -XX:SurvivorRatio=10" ndscprm/geonetwork:3.10.2
```

**Heap em percentual da memória do container:** o heap acompanha o limite de memória, sem precisar alterar o `JAVA_OPTS` quando o limite muda. Exemplo com limite de 2GB: heap inicial de 1GB (50%) e máximo de 1,5GB (75%).

```bash
docker run -m 2g -e JAVA_OPTS="-server -Djava.awt.headless=true -XX:InitialRAMPercentage=50.0 -XX:MaxRAMPercentage=75.0 -XX:NewRatio=2 -XX:SurvivorRatio=10" ndscprm/geonetwork:3.10.2
```

Cuidados com o modo percentual:
- **Valores decimais:** no Java 8, os percentuais precisam ser escritos como decimais (`75.0`). Com `75`, a JVM recusa a opção e não inicia (`Improperly specified VM option`).
- **Sem `-Xms`/`-Xmx`:** remova os dois. Eles têm precedência sobre os percentuais, que passariam a ser ignorados.
- **Limite obrigatório:** defina `limits.memory` (ou `docker run -m`). Sem limite, o percentual é calculado sobre a memória do host inteiro.
- **Margem de 25%:** não suba o `MaxRAMPercentage` muito acima de 75%. O restante é usado pela memória fora do heap.

Para conferir o heap calculado dentro do container: `java -XX:MaxRAMPercentage=75.0 -XX:+PrintFlagsFinal -version | grep MaxHeapSize`.

## Imagem INDE

A imagem `-inde` aplica sobre a base as customizações fornecidas pelo IBGE para a Infraestrutura Nacional de Dados Espaciais. Os arquivos ficam em [inde/src/](inde/src/), cada conjunto com seu `LEIAME.txt`:
- **Perfis MGB:** Perfil MGB, completo e sumarizado (ISO 19139).
- **Perfil MGB 2:** ISO 19115-3.
- **Correções:** traduções para português, migrações de banco e ajustes de configuração.

As customizações foram feitas para o GeoNetwork **3.10.2** e só são publicadas para essa versão.

Um diretório de dados criado pela imagem base pode ser reaproveitado pela INDE: no início, o entrypoint copia os perfis MGB para o volume (veja [Perfis de metadados no diretório de dados](#perfis-de-metadados-no-diretório-de-dados)). Builds da imagem anteriores a essa cópia não fazem isso, e o volume fica sem os perfis MGB.

Depois do primeiro deploy, carregue os modelos dos perfis:
1. Entre como administrador.
2. Abra **Console de Administrador → Metadados e Modelos**.
3. Marque os perfis MGB.
4. Clique em **Carregar modelos para os padrões selecionados**.

## OpenShift e Kubernetes

### Usuário de execução

As imagens rodam com UID 1000 e GID 0 (`USER 1000:0`). Qualquer outro UID também funciona, desde que pertença ao grupo 0, como o UID arbitrário da SCC `restricted-v2` do OpenShift. Os diretórios em que o GeoNetwork escreve são graváveis pelo grupo 0, e o entrypoint registra o UID em execução via [nss_wrapper](https://cwrap.org/nss_wrapper.html), com `HOME=/tmp`.

Os arquivos que o GeoNetwork cria no diretório de dados (banco H2, índice, arquivos enviados) também ficam graváveis pelo grupo 0, graças a `UMASK=0007`. Assim, um volume criado por um UID pode ser reaproveitado por outro do mesmo grupo, por exemplo depois de recriar o projeto no OpenShift ou ao trocar o `docker run --user`. Volumes criados por versões anteriores da imagem, que gravavam com permissão `rw-r-----`, precisam de um ajuste único: `chmod -R g=u` no volume.

### Healthcheck e probes

A imagem traz o script `/usr/local/bin/healthcheck`, usado pelo `HEALTHCHECK`. Ele consulta `GET /geonetwork/srv/eng/info?type=site`, sem login, e só considera o container saudável quando a resposta contém os dados do catálogo. O check falha em três situações:
- o GeoNetwork ainda não terminou de iniciar;
- o banco está fora do ar;
- a inicialização do GeoNetwork falhou, por exemplo por falta de permissão no diretório de dados.

Na última situação, o GeoNetwork continua respondendo HTTP 200 com uma página de erro, por isso o script verifica o conteúdo da resposta, e não só o código HTTP.

O OpenShift e o Kubernetes ignoram o `HEALTHCHECK` da imagem. Configure as probes no Deployment. Como `httpGet` só verifica o código HTTP, as probes de startup e readiness usam `exec` com o mesmo script:

```yaml
startupProbe:
  exec:
    command: ["healthcheck"]
  periodSeconds: 10
  timeoutSeconds: 10
  failureThreshold: 30   # até 5 min para iniciar
readinessProbe:
  exec:
    command: ["healthcheck"]
  periodSeconds: 10
  timeoutSeconds: 10
livenessProbe:
  tcpSocket:
    port: 8080
  periodSeconds: 30
  failureThreshold: 3
```

A liveness verifica só a porta. Reiniciar o pod não resolve uma queda do banco nem um erro de permissão ou de configuração; nesses casos, a readiness tira o pod do Service até o problema ser resolvido, e os logs mostram a causa.

Os endpoints próprios do GeoNetwork não servem para probes:
- `/geonetwork/criticalhealthcheck` retorna 500 enquanto o catálogo está vazio;
- `/geonetwork/warninghealthcheck` retorna 500 sem Elasticsearch;
- na imagem, esses endpoints e o `/geonetwork/expensivehealthcheck` exigem login com perfil `Monitor` ou `Administrator`.

### Memória

Defina `resources.limits.memory` de acordo com o modo de heap escolhido (veja [Memória da JVM](#memória-da-jvm)). Exemplo com heap percentual:

```yaml
env:
  - name: JAVA_OPTS
    value: "-server -Djava.awt.headless=true -XX:InitialRAMPercentage=50.0 -XX:MaxRAMPercentage=75.0 -XX:NewRatio=2 -XX:SurvivorRatio=10"
resources:
  requests:
    memory: 2Gi
  limits:
    memory: 2Gi
```

### Sistema de arquivos somente leitura

Com `readOnlyRootFilesystem: true`, monte volumes graváveis (`emptyDir`, ou PVC no caso do diretório de dados) em:

| Caminho | Uso |
|---|---|
| `/tmp` | nss_wrapper e log do GeoNetwork |
| `/usr/local/tomcat/work` | Arquivos de trabalho do Tomcat |
| `/usr/local/tomcat/temp` | Arquivos temporários da JVM |
| `/srv/geonetwork/data` | Diretório de dados (inclui o banco H2) |

Funciona com todos os tipos de banco.

### Logs

Todos os logs vão para a saída padrão do container (`docker logs`, `oc logs`): Tomcat, log de acesso e GeoNetwork. Nada é gravado em `/usr/local/tomcat/logs`.

O GeoNetwork também mantém uma cópia em `/tmp/geonetwork.log`, limitada a 10MB mais um arquivo de backup. Essa cópia existe porque o console de administração lê o log a partir dela.

## Build

### Build args

| Argumento | Padrão | Imagem |
|---|---|---|
| `GEONETWORK_VERSION` | `3.10.2` | Base: tag do GeoNetwork a compilar |
| `GEONETWORK_GIT_URL` | `https://github.com/geonetwork/core-geonetwork.git` | Base: repositório do código-fonte |
| `MAVEN_IMAGE_TAG` | `3.8-eclipse-temurin-8` | Base: imagem do estágio de compilação |
| `TOMCAT_IMAGE_TAG` | `8.5-jre8-temurin-jammy` | Base: imagem final |
| `MAVEN_OPTS` | `-Xmx512M` | Base: opções da JVM do Maven |
| `GEONETWORK_DATA_DIR` | `/srv/geonetwork/data` | Base: diretório de dados criado na imagem |
| `GEONETWORK_IMAGE_REPOSITORY` | `docker.io/ndscprm/geonetwork` | INDE: repositório da imagem base |
| `GEONETWORK_IMAGE_TAG` | `3.10.2` | INDE: tag da imagem base |

### Docker

A imagem base compila o GeoNetwork com Maven, e a primeira compilação leva cerca de 15 minutos. As dependências ficam num cache do BuildKit, que deixa os builds seguintes mais rápidos.

```bash
docker build -t ndscprm/geonetwork:3.10.2 .
```

A imagem INDE é construída sobre uma imagem base já existente. Para testar a INDE com uma base construída localmente:

```bash
docker build -t ndscprm/geonetwork:3.10.2-inde \
  --build-arg GEONETWORK_IMAGE_REPOSITORY=ndscprm/geonetwork \
  --build-arg GEONETWORK_IMAGE_TAG=3.10.2 \
  inde/
```

### Podman

O Podman gera imagens no formato OCI por padrão, e esse formato descarta as instruções `HEALTHCHECK` e `SHELL` do Dockerfile. Sem elas, a imagem fica sem healthcheck e o build do Maven pode não falhar quando deveria. Use sempre `--format docker`:

```bash
podman build --format docker -t ndscprm/geonetwork:3.10.2 .
podman build --format docker -t ndscprm/geonetwork:3.10.2-inde \
  --build-arg GEONETWORK_IMAGE_REPOSITORY=localhost/ndscprm/geonetwork \
  --build-arg GEONETWORK_IMAGE_TAG=3.10.2 \
  inde/
```

O cache do Maven funciona no Podman 4.0 ou superior e pode ser limpo com `podman system prune --build`.

### CI

O workflow [.github/workflows/docker-image.yml](.github/workflows/docker-image.yml) constrói as duas imagens em amd64 e arm64 a cada push em `main` e em pull requests que alteram os arquivos da imagem. Nesses casos, ele só verifica o build, sem publicar.

A publicação no Docker Hub acontece todo mês ou num disparo manual. Antes de criar as tags, o CI analisa as duas imagens, nas duas arquiteturas, com dois analisadores de vulnerabilidades, os mesmos das imagens `ndscprm/gdal`:

* **Trivy:** pacotes do Ubuntu. Ignora os JARs, que exigiriam baixar a base Java dele (cerca de 1 GB) a cada execução.
* **Grype:** a imagem inteira, inclusive os JARs do GeoNetwork e das bibliotecas dele.

Os resultados vão para a aba **Security** do GitHub (categorias `trivy-<imagem>-<arch>` e `grype-<imagem>-<arch>`, com `<imagem>` `3.10.2` ou `3.10.2-inde`), em todas as severidades. Do Grype só sobe o que o Trivy não reportou (mesma vulnerabilidade no mesmo pacote), para o mesmo problema não aparecer duas vezes. As vulnerabilidades não bloqueiam a publicação, mas uma falha da análise bloqueia: nenhuma tag é criada.

## Limitações conhecidas

Os problemas abertos estão em [PENDENCIAS.md](PENDENCIAS.md). O principal para quem opera a imagem é que o Tomcat 8.5 está fora de suporte desde março de 2024.

## Referências

- [GeoNetwork 3.10: instalação a partir do código-fonte](https://geonetwork-opensource.org/manuals/3.10.x/en/install-guide/installing-from-source-code.html)
- [INDE: instalação do GeoNetwork](https://inde.gov.br/Suporte/InstalacaoGN)
- [OpenShift: imagens com UID arbitrário](https://docs.openshift.com/container-platform/latest/openshift_images/create-images.html#use-uid_create-images)

Mantido por Carlos Eduardo Mota (SGB/CPRM).
