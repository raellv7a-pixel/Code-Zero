# Manual operacional de releases do Style-X

**Leitura obrigatória antes de publicar, instalar ou reverter o Style-X.** Este manual é para o mantenedor e para sessões futuras de desenvolvimento. Para quem só quer atualizar a shell, veja [Atualizações do Style-X](style-x-updates.md). Para saber o que já foi verificado nesta máquina, veja o [registro de continuidade](../CODE-ZERO-STATUS.md#canal-de-releases-style-x).

Para a ponte `2.33.87-14` e releases `code-zero-*`, siga também o manual
[Atualizações da plataforma Code-Zero](code-zero-platform-updates.md).

## 1. Separe desenvolvimento, release e sessão ativa

| Camada | Fonte de verdade | O que fazer nela |
| --- | --- | --- |
| Desenvolvimento | `~/Projetos/Code-Zero`, branch `code-zero/shell` | Editar o código e validar no Hyprland isolado. Preservar alterações locais fora do escopo. |
| Distribuição | [GitHub Releases de `raellv7a-pixel/Code-Zero`](https://github.com/raellv7a-pixel/Code-Zero/releases) | Publicar o lote assinado de um SHA aprovado. A tag é `style-x-<pkgver>-<pkgrel>`. |
| Produção | Pacote `ryoku-style-x-pilot`, runtime `pilot`, em Arch/CachyOS com Hyprland | Instalar pelo Prism, autorizar pelo PolicyKit e aplicar reiniciando apenas a shell. |

O helper da `2.33.87-11` ignora `companion.x86_64` e não pede ao Pacman para baixar dependências. A `2.33.87-12` é uma ponte compatível com o supervisor antigo; só muda o atualizador e sua tela. Depois da ponte, o helper encontra a `2.33.87-13` pelo campo `next` do manifesto assinado e instala **piloto e supervisor na mesma transação**. Não mova o ponteiro `latest` diretamente da `-11` para a `-13`: o consumidor antigo anunciaria uma instalação que não pode aplicar.

Depois de instalar a `-13`, o helper deixa de consultar `latest`. Ele enumera as releases públicas de `raellv7a-pixel/Code-Zero` pela API do GitHub e consulta a maior versão `style-x-<pkgver>-<pkgrel>` segundo `vercmp`, nunca abaixo do piloto instalado. O GitHub só indica **onde** procurar: o helper exige pré-release pública, manifesto da tag exata assinado pela chave fixa e arquivos publicados que correspondam ao manifesto. O cliente não usa notas do GitHub, não confia na ordem da lista e não recua para uma candidata anterior quando a escolhida está incompleta.

Se uma mudança depende de um backend novo ou de alterações em `ryoku-hub`, Ryogami, no provedor do compositor ou no mapa de atalhos, não presuma que o instalador consegue entregá-los. A prévia compila auxiliares do checkout: passar nela não prova compatibilidade com a base instalada. Teste a transação com a base de produção e confirme o caminho real de instalação antes de anunciar uma atualização pelo Prism.

Não publique para o upstream da Ryoku e não mova `main`. Não use `ryoku update`, `ryoku track` ou `pacman -Syu` para entregar o piloto. O repositório `[ryoku]` desta máquina continua em `file:///var/lib/code-zero/repo`, com assinatura obrigatória do banco e dos pacotes. É esperado que ele fique atrás da versão instalada pelo canal GitHub. As consultas do canal usam `codeZeroUpdates.interval` e `codeZeroUpdates.notify`, não a configuração legada `ryoku-hub config get update_interval`. Mantenha a consulta legada desligada se essa era a configuração do host.

## 2. Preparar a revisão candidata

1. Desenvolva no checkout e homologue primeiro a alteração de comportamento. Não edite `/opt/ryoku/style-x` nem os atalhos, monitores ou preferências da sessão real para fazer a prévia funcionar.
2. Em [`release/repo/style-x-pilot/PKGBUILD`](../release/repo/style-x-pilot/PKGBUILD), incremente `pkgrel` para uma mudança do fork com o mesmo `pkgver`. A nova versão deve ser estritamente maior segundo `vercmp`, não pela ordem alfabética de tags.
   Para publicar depois da migração, a versão também tem de superar o topo público do canal. A candidata precisa funcionar diretamente a partir da `-13`, sem instalar pré-releases intermediárias. O publicador inclui o supervisor compatível indicado pela dependência do piloto. Se houver atualizações para apps ou componentes já instalados, preserve-as no plano `<versão>.apps.tsv` da nova candidata para que quem pulou uma release também as receba.
3. Grave as notas em UTF-8, por convenção `release/repo/style-x-pilot/<versão>.txt`. Use texto simples, até 12.000 bytes, com as mudanças que o usuário vai perceber. As notas precisam fazer sentido para quem pulou uma versão. O Prism mostra as notas completas; o aviso mostra um trecho.
4. Depois da aprovação das mudanças, faça commit seletivo do código, da receita e das notas. Preserve os hooks e as alterações de terceiros. No OMP, use o mecanismo de commit seletivo da sessão. Resolva o SHA exato e use-o até o fim; um `HEAD` móvel não identifica o lote aprovado.

**Dependências do mantenedor:** host Arch/CachyOS com as dependências da receita, `makepkg`, Git, GnuPG e `gh` autenticado com permissão de publicar no fork. O montador usa os objetos Git fixados em [`assemble-style-x.sh`](../release/repo/assemble-style-x.sh) nos clones `../iNiR` e `local/inir-hub`, não sua árvore de trabalho. Se necessário, aponte os clones via `RYOKU_STYLE_X_INIR` e `RYOKU_STYLE_X_INIR_HUB`. As demais entradas precisam corresponder aos hashes de [`style-x-inputs.tsv`](../release/repo/style-x-inputs.tsv). `SRCDEST` permite usar um cache de fontes; o publicador também aproveita arquivos válidos em `local/style-x-inputs`. Não substitua pinos ou hashes só para destravar um build.

Para o piloto atual, `qt6-shadertools` fornece o `qsb` que recompila as
quatro variantes do shader da moldura. É dependência de build, não de execução.

A chave de produção tem fingerprint `E8837C21F19B66BCBE2101CB4953581BDC44A140`. Por padrão, o chaveiro de assinatura fica em `~/.local/share/code-zero/release-gnupg`. O mantenedor autoriza pelo **Pinentry**. Não execute o build como root, não copie a chave privada para o checkout, GitHub ou CI e não peça a senha no chat. A única chave que viaja no pacote é a [pública](../release/repo/style-x-pilot/release-key.asc).

## 3. Gerar e testar antes de publicar

No checkout do Code-Zero, em Bash, substitua o SHA e a versão pelos da candidata:

```bash
sha=SHA_COMPLETO_APROVADO
version=VERSAO_DA_CANDIDATA
notes="release/repo/style-x-pilot/$version.txt"
bash release/repo/publish-style-x.sh "$sha" "$notes"
```

**Sem `--publish` nada é enviado ao GitHub.** O script empacota em um worktree descartável do SHA indicado e imprime `Tag:`, `Revision:`, `Artifacts:` e `Status: signed locally; not published`. Guarde a linha `Artifacts:`. O diretório fica em `${XDG_STATE_HOME:-$HOME/.local/state}/code-zero/style-x-releases/`. Ele deve conter:

- `code-zero.asc`: manifesto OpenPGP com versão, tag, SHA Git, notas e metadados do pacote (nome, tamanho e SHA-256 por arquitetura);
- `ryoku-style-x-pilot-<versão>-<arquitetura>.pkg.tar.zst`: o pacote real;
- o `.sig` correspondente: assinatura separada do pacote.

O publicador também inclui o supervisor exigido (desde a `-13`) e os apps/componentes do plano da versão, com uma assinatura por pacote. Ele prepara **uma arquitetura por release**. O host homologado é `x86_64`; não anuncie uma build para `aarch64` sem empacotar e testar nessa arquitetura. O pacote deve ser legível por um usuário comum: o `PKGBUILD` recusa arquivos não legíveis ou diretórios não atravessáveis. Essa checagem pega o problema do wallpaper da primeira release, que podia passar despercebido quando a prévia extraía o arquivo com o mesmo usuário que o empacotou.

### DP-2: prévia do código e do pacote exato

Use a **sessão gráfica do Hyprland**, com DP-2 conectado. No terminal A, para testar o código em desenvolvimento:

```bash
python3 release/repo/qa/style-x-preview.py run --upstream --desktop-lab --dual-output --language pt_BR
```

No terminal B, `report` precisa indicar `hostOutput: DP-2`. A saída Wayland interna visível é `WAYLAND-1`; `--dual-output` adiciona `STYLE-X-HEADLESS`. Use somente o controlador para comandos e capturas do laboratório:

```bash
preview=release/repo/qa/style-x-preview.py
python3 "$preview" report
python3 "$preview" ctl hub open displays
python3 "$preview" capture monitores-dp2.png
```

Para mudanças em workspaces especiais, use um Lab novo com `--dual-output`,
sem janelas abertas. Copie e rode a regressão no ambiente isolado:

```bash
lab=$(python3 "$preview" report | jq -r .scratch)
cp tests/ui/style-x-special-workspaces.py "$lab/"
python3 "$preview" exec python3 /preview/style-x-special-workspaces.py
python3 "$preview" stop
```

Para o Menu de Aplicativos, abra um Lab separado (`--workspace app-menu`):

```bash
python3 release/repo/qa/style-x-preview.py --workspace app-menu run --upstream --desktop-lab --dual-output --language pt_BR
```

Em outro terminal:

```bash
preview=release/repo/qa/style-x-preview.py
lab=$(python3 "$preview" --workspace app-menu report | jq -r .scratch)
cp tests/ui/style-x-{app-menu,media}.py "$lab/"
for scenario in geometry launch organization themes; do
    python3 "$preview" --workspace app-menu exec python3 /preview/style-x-app-menu.py "$scenario" || break
done
```

As capturas ficam em `$lab/style-x-app-menu/`. A matriz enumera os temas da
instância do Lab, alterna os estilos de controles em claro/escuro e exercita
a Dock nas duas saídas. Revise as capturas: a comparação estrutural da
geometria não substitui a inspeção visual da curva, do contraste e dos ícones.
Um reinício da shell nesse Lab não comprova reinício do sistema nem uma
atualização de pacote.

Para Privacidade, Modo Streamer e Hotspot, siga a [matriz do Lab dedicada](style-x-privacy-hotspot.md#matriz-de-homologação). A prévia gráfica não acessa a rede do host; o aceite do firewall e do boot exige uma VM separada.

As capturas e os eventos Wayland ficam em `$lab/special-workspaces/`. O teste
cobre a dock com e sem janela, revelação pela borda, transferência entre saídas
e ciclos de recolher/restaurar com `follow_mouse` 0 e 1. Para homologar um
pacote, o Lab precisa executar também o provedor e os scripts Hyprland da
candidata; atualizar só o payload QML do Style-X não leva estas correções.
O Lab do checkout também fornece `Ryoku.Ui.Singletons.Wm` atualizado. No
instalado, esse módulo pertence a `ryoku-desktop`, separado do
`ryoku-desktop-hyprland` (provedor e scripts) e de `ryoku-shell` (supervisor).
O atualizador da `2.33.87-13` rejeita `ryoku-desktop` no manifesto. Não publique
uma candidata que dependa desse módulo novo enquanto a base de produção não
puder recebê-lo pelo fluxo homologado.

**Entrega pendente: workspaces especiais.** O código e a regressão gráfica
estão no checkout; a `2.33.87-13` não contém essas correções. Depois que o
novo canal estiver homologado, a primeira candidata com essa entrega deve
incluir a base QML `ryoku-desktop`, o provedor e os scripts
`ryoku-desktop-hyprland`, o supervisor `ryoku-shell` que retransmite o estado,
e a Style-X. Rode a regressão acima com os arquivos dos pacotes instalados
no Lab antes de propor publicação. Não altere o compositor.

**Limitação upstream: Hyprland 0.57.2.** O toggle nativo do workspace especial
pode manter o foco de teclado na janela que acabou de ocultar, sobretudo com o
workspace convencional vazio. No Lab, fechar o Prism voltou a abrir o
especial. Atualizar a posição do cursor sem deslocá-lo não limpou esse foco.
Isso é distinto de recolher a janela com `Super+H`, corrigido na integração da
Code-Zero. O compositor não foi modificado; acompanhe as discussões
[#10335](https://github.com/hyprwm/Hyprland/discussions/10335) e
[#16399](https://github.com/hyprwm/Hyprland/discussions/16399) no Hyprland.

Depois de preparar o lote assinado, teste **o mesmo arquivo que será publicado**. No terminal A:

```bash
version=VERSAO_DA_CANDIDATA
bundle=DIRETORIO_EXATO_IMPRESSO_EM_ARTIFACTS
pkg="$bundle/ryoku-style-x-pilot-$version-$(uname -m).pkg.tar.zst"
python3 release/repo/qa/style-x-preview.py run --pilot "$pkg" --dual-output --language pt_BR
```

No terminal B:

```bash
preview=release/repo/qa/style-x-preview.py
python3 "$preview" report
python3 "$preview" ctl bar runtime pilot
python3 "$preview" ctl bar runtime     # aguarde a transição e confirme: pilot
python3 "$preview" ctl hub open updates
python3 "$preview" capture atualizacoes-dp2.png
```

O laboratório não tem rede nem barramento PolicyKit do host. Para alterações na interface de atualização, use o **manifesto real assinado do lote** como entrada de teste offline para o verificador, com uma versão instalada anterior no ambiente isolado. Não injete uma notificação pronta nem trate esse teste como instalação real. O aceite visual deve cobrir aviso, ação que abre o changelog em português, versão oferecida, notas e botão de instalação. Se mexer em monitores, identifique e arraste as duas saídas; verifique que aplicar pede confirmação e que expirar reverte. Registre caminho dos prints, SHA e nome do pacote. O `report` inicial pode registrar o runtime embutido: valide o valor de `ctl bar runtime` **depois** da ativação. `stop` encerra só a prévia.

Para mudanças no verificador, rode também o teste focado: `PYTHONDONTWRITEBYTECODE=1 python3 release/repo/style-x-pilot/test_code_zero_update.py -v`.

## 4. Publicar o mesmo lote aprovado

Na mesma configuração de shell em que `sha`, `notes` e `bundle` apontam para a candidata aprovada, execute:

```bash
bash release/repo/publish-style-x.sh --publish --reuse "$bundle" "$sha" "$notes"
```

Não use `--publish` sem `--reuse` no fluxo normal: isso assina um lote novo, e não o arquivo testado. Use um publicador por vez. O script revalida pacote, assinaturas, SHA e notas, faz push sem força para `refs/heads/code-zero/shell`, prepara a release como rascunho e verifica os arquivos enviados antes de publicá-la.

A partir da `-14`, toda release oficial do canal sai como **pré-release pública** com `make_latest=false`. Não use pré-release pública `style-x-<versão>` para experimentos que ainda não foram aprovados: mantenha-os locais ou em rascunho. O publicador exige `style-x-2.33.87-12` em `/latest`, `style-x-2.33.87-13` na lista pública e uma versão maior que a maior release pública Style-X. Depois de publicar, verifica o topo pela mesma descoberta do helper, confere os arquivos declarados e compara o manifesto público com o lote aprovado.

Se a rede falhar ou a API ainda não enxergar a release, repita o comando com **os mesmos três argumentos**. Se uma tag, notas ou arquivos remotos divergirem, investigue; não sobrescreva nem force push. Depois de publicada, qualquer correção exige versão maior e nova release. Nunca mude `/latest` nem apague ou substitua os arquivos das duas etapas da migração.

### Exceção: primeira migração do supervisor

Só após aprovação do SHA e da publicação, prepare e valide dois lotes do
mesmo commit aprovado. A fase local não publica nem altera o host.

```bash
publisher=release/repo/publish-style-x.sh
notes12=release/repo/style-x-pilot/2.33.87-12.txt
notes13=release/repo/style-x-pilot/2.33.87-13.txt
bash "$publisher" "$sha" "$notes13"
bash "$publisher" --bridge "$sha" "$notes12"
```

Depois de homologar esses arquivos (`bundle13` e `bundle12`), publique nesta
ordem; os comandos abaixo são separados da fase local:

```bash
bash "$publisher" --publish --reuse "$bundle13" "$sha" "$notes13"
bash "$publisher" --bridge --publish --reuse "$bundle12" "$sha" "$notes12"
```

A `-13` fica pública como pré-release e não toma `latest`. A promoção da
`-12` para `latest` exige a `-13` assinada, completa e no mesmo SHA. Preserve
ambas as tags e seus arquivos: clientes antigos precisam da ponte, clientes
com a ponte ainda precisam da `-13`, e só depois da `-13` usam a descoberta
das pré-releases. Não há um segundo ponteiro mutável.

No laboratório, `release/repo/qa/style-x-pacman-lab.py` permite usar o
atualizador dos pacotes instalados, a verificação GPG e o Pacman reais com
um espelho privado de arquivos e um banco descartável. O controlador
`style-x-preview.py run --installed-root … --dual-output` usa o QML e o
executável que o Pacman instalou; `restart-installed` substitui apenas o
daemon do laboratório na mesma sessão. Não confunda essa prova com
autorização PolicyKit, descarregamento de unidades do systemd real ou
validação física em produção.

Para simular a descoberta no laboratório sem rede, coloque `releases-1.json`
ao lado do diretório `latest` e dos diretórios das tags. O arquivo usa o mesmo
formato da lista REST do GitHub: um array com `tag_name`, `draft`, `prerelease`
e `assets` por release. Cada arquivo tem `name`, `state: "uploaded"` e
`size` em bytes; `digest`, quando presente, usa `sha256:<hex>`. Inclua
`code-zero.asc`, os pacotes e suas assinaturas `.sig`.

Depois, confirme a tag e o SHA publicados com `gh release view`, e a versão oferecida com `code-zero-update check` numa instalação de teste. No corte inicial, teste a sequência `-11 → -12 → -13`; para releases seguintes, teste a partir da `-13` e da última versão distribuída. O GitHub pode demorar a refletir a publicação: confira `/latest` e a lista pública antes de repetir a consulta. Não reconstrua nem publique outra release para contornar a propagação.

## 5. Instalar e verificar

Em **Configurações › Atualizações**, confira versão e notas, clique em **Instalar**, autentique na janela do sistema e selecione **Reiniciar shell** ao final. A consulta é sem privilégios. Na ação autenticada, a shell passa a **tag e o SHA-256 do manifesto que mostrou** ao helper. Ele baixa da tag, não de `latest`; revalida o manifesto com a chave fixa, recusa pacote de outra arquitetura ou versão não mais nova e valida tamanho, hash e assinatura do pacote. O Pacman exige assinatura na transação local, sem sincronizar repositórios ou buscar dependências. A autenticação não autoriza instalar uma versão diferente da exibida.

Se a interface não estiver acessível, o equivalente para um mantenedor é `pkexec /usr/bin/code-zero-update install TAG DIGEST`. Use somente `tag` e `digest` da saída recém-conferida de `code-zero-update check` com `state: available`; leia as notas antes. No canal migrado, `current` significa que a candidata verificada corresponde ao piloto instalado e não há pacotes instalados a atualizar no lote. `unsupported` significa que a candidata assinada não oferece pacote para a arquitetura. Uma falha da API, lista sem versão igual ou superior à instalada, lista que não termina em até cinco páginas de até 100 releases, manifesto inválido ou arquivos declarados ausentes produz erro, não `current`. Uma lista HTTPS por si só não prova que a API já anuncia todas as releases; confirme a propagação quando houver uma publicação conhecida.

Após a instalação e a recarga, confirme:

```bash
pacman -Q ryoku-style-x-pilot
code-zero-update check
ryoku-shell bar runtime
pacman-conf --repo ryoku Server SigLevel
```

A versão instalada deve ser a publicada, o runtime deve ser `pilot` e `[ryoku]` deve continuar local, exigindo assinaturas. Confira a interface nos monitores físicos sem alterar sua disposição, compare as configurações pessoais relevantes se coletou um estado anterior e registre qual caminho foi testado (aviso/Prism no laboratório ou instalação real pelo helper). Não reinicie o Hyprland nem a máquina para validar a shell.

## 6. Recuperação e primeiro acesso

| Situação | Ação |
| --- | --- |
| Piloto novo falhou | O daemon mantém `pilot`, registra a causa e tenta de novo. `ryoku-shell bar runtime embedded` é a recuperação manual, sem trocar pacotes; depois de corrigir, use `ryoku-shell bar runtime pilot`. |
| Precisa reparar/reverter arquivos | Reinstale o par correspondente assinado em uma única transação e reinicie o serviço de usuário; o helper não faz downgrade. Não volte à `-11` ou outra versão com recarga legada para recuperar esta migração. Pacman rejeita dependências incompatíveis, mas não é um snapshot do disco: interrupções depois do início do commit precisam de reparo explícito. |
| Não há Atualizações ou helper instalado | Comece por uma base Code-Zero compatível e instale a ponte assinada uma vez, conforme o procedimento abaixo. |
| O manifesto mudou, assinatura falhou ou autorização foi cancelada | Não contorne a guarda. Consulte novamente se o manifesto mudou; para assinatura, confira o lote da release; em cancelamento, só retome com nova autorização. |

**Melhoria futura, fora desta migração:** substituir a interface embutida
divergente por uma última versão funcional conhecida da Style X. A versão
anterior e seu supervisor devem ser tratados como um par assinado e
verificado; o retorno deve ser explícito, sem iniciar dois runtimes.

### Primeiro acesso ou adoção tardia

Se o piloto já está instalado: da `-11` consulte e instale primeiro a `-12`,
consulte novamente e instale a `-13` junto com o supervisor. Siga as notas
de cada etapa ao recarregar a shell. Da `-12`, comece na consulta da `-13`;
da `-13` em diante, consulte normalmente e instale a versão apresentada.
Não salte a ponte copiando um pacote novo de outra tag.

Se não há piloto, este procedimento serve para uma base Code-Zero
`x86_64` já configurada pelo mantenedor: dependências presentes (incluindo
`ryoku-shell` a partir de `1:1.1.1.r6235.g3f4f6ee.czlab-5` com o perfil de
gravação), `[ryoku]` local e chave de release **já confiável no Pacman**.
Não use em uma instalação genérica da Ryoku. Se faltar base ou confiança,
provisione-a pelo mecanismo local já confiável; não importe uma chave
baixada junto com os arquivos. Instale o pacote da ponte exata e sua assinatura:

```bash
(
    set -eu
    test "$(uname -m)" = x86_64
    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT
    key=E8837C21F19B66BCBE2101CB4953581BDC44A140
    url=https://github.com/raellv7a-pixel/Code-Zero/releases/download/style-x-2.33.87-12
    name=ryoku-style-x-pilot-2.33.87-12-x86_64.pkg.tar.zst
    for file in "$name" "$name.sig"; do
        curl -q --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
            --output "$work/$file" "$url/$file"
    done
    sudo pacman-key --export "$key" > "$work/release.asc"
    gpg --no-options --batch --dearmor --output "$work/release.gpg" "$work/release.asc"
    gpgv --homedir "$work" --keyring "$work/release.gpg" "$work/$name.sig" "$work/$name"
    test "$(pacman -Qp -- "$work/$name")" = 'ryoku-style-x-pilot 2.33.87-12'
    printf '%s\n' '[options]' 'Architecture = auto' 'SigLevel = Required' 'LocalFileSigLevel = Required' \
        > "$work/pacman.conf"
    sudo pacman --config "$work/pacman.conf" -U -- "$work/$name"
)
```

Se o Pacman recusar assinatura ou dependências, não prossiga. Depois de
confirmar `pacman -Q ryoku-style-x-pilot` na `-12`, faça
`code-zero-update check`: confira `state: available`,
`tag: style-x-2.33.87-13` e as notas. Autorize somente a tag e o digest
exibidos, como descrito na seção 5. Sem gravação em andamento, recarregue
apenas a shell como indicam as notas da `-13`. Se a base ainda estiver
no runtime embutido, selecione o piloto com `ryoku-shell bar runtime pilot`.
Só então consulte o canal para procurar versões posteriores.

**Pontos de entrada para manutenção:** [`publish-style-x.sh`](../release/repo/publish-style-x.sh) prepara/publica; [`PKGBUILD`](../release/repo/style-x-pilot/PKGBUILD) e [`assemble-style-x.sh`](../release/repo/assemble-style-x.sh) montam o payload; [`code-zero-update`](../release/repo/style-x-pilot/code-zero-update) e a [política PolicyKit](../release/repo/style-x-pilot/org.codezero.stylex.update.policy) controlam a transação; [`IrisCodeZeroUpdates.qml`](../ryoku/shell/quickshell/inir/port/IrisCodeZeroUpdates.qml) e [`IrisUpdateSettings.qml`](../ryoku/shell/quickshell/inir/port/IrisUpdateSettings.qml) fazem o aviso e a experiência no Prism.
