# Atualizações da plataforma Code-Zero

## Canal e compatibilidade

- Releases oficiais da plataforma usam `code-zero-<versão>`, manifesto v2 e pré-release pública sem mudar `/latest`. O helper v1 não enxerga esse namespace: instalações antigas migram por `style-x-2.33.87-12 → -13 → -14` antes do canal da plataforma. `/latest` continua em `style-x-2.33.87-12`. Não substitua arquivos ou manifestos já públicos.
- A numeração do canal é independente da versão do piloto e dos pacotes do desktop. Pacotes locais e builds de desenvolvimento não criam tags nem escrevem o registro de releases oficiais aceitas.
- Em uma instalação nova, primeiro instale a base compatível com as dependências da distribuição, depois a ponte assinada. O canal não é um instalador de Arch/CachyOS nem troca `hyprland`, `pacman`, chaves ou a configuração dos repositórios do sistema.

## Preparar o lote sem publicar

1. Fixe um SHA que contenha só as mudanças aprovadas. Inclua um plano em `release/repo/platform/<versão>.json` e notas UTF-8. Para cada pacote próprio, indique a receita, identidade com época e release, arquitetura, descrição e modalidade: `required`, `optional` ou `if-installed`. O modo opcional começa desmarcado. Um novo app, inclusive QML, pode ser um pacote próprio ou parte da base; não requer mudança no verificador para um novo nome reservado.
   Para oferecer um app nativo no Prism, declare um pacote próprio `code-zero-app-<slug-com-hífens>` com `mode: optional`, receita, descrição e dependências explícitas. O título vem do slug. O pacote aparece desmarcado, mesmo sem atualização da plataforma pendente. Mantenha a entrada no topo do canal enquanto o app continuar disponível. Não é necessário mudar o verificador nem criar uma ação PolicyKit por aplicativo.
2. Use o publicador existente sem `--publish`: `bash release/repo/publish-style-x.sh --platform-bridge SHA release/repo/style-x-pilot/2.33.87-14.txt` para a ponte e `bash release/repo/publish-style-x.sh --platform VERSÃO SHA release/repo/platform/VERSÃO.txt` para o lote. A preparação lê o plano do SHA, empacota as receitas e verifica as identidades internas; não empacota alterações alheias da árvore de trabalho. Preserve o diretório de artefatos e a lista de hashes.
   Para reaproveitar pacotes próprios sem mudança de versão, omita `recipe` nessas entradas e passe `--carry-from DIR` com o lote oficial anterior. O publicador confere o manifesto e conserva os arquivos e assinaturas exatos. Na publicação por `--reuse`, passe apenas o diretório do lote novo já homologado.
3. Dependências da distribuição entram apenas quando necessárias e explicitamente declaradas no plano (`role: dependency`), com o arquivo e a assinatura de origem em `--inputs DIR`. O publicador verifica a assinatura de origem antes de incluir o arquivo no lote Code-Zero. O cliente pode instalar a dependência ausente, não atualizar nem remover uma dependência da distribuição já instalada. Se uma versão externa for incompatível, o Pacman rejeita o plano; resolva pela distribuição em outra transação.
4. `replaces` indica alvos próprios retirados ao instalar o substituto; `remove` declara retiradas próprias sem substituto. Não há remoção implícita, cascata nem `--overwrite`. O pacote do atualizador, a base e o supervisor não podem ser alvos de remoção. Recuse empacotar uma alteração se a dependência ou um conflito exigir uma operação fora do lote aprovado.
5. Teste o lote exato com `style-x-pacman-lab.py`. Pelo menos a primeira migração também precisa de um guest com login1 e PolicyKit reais: os hooks de proteção contra suspensão da base não são testáveis em uma raiz Pacman sem systemd. Para revisar o plano no Prism sem acesso à rede, abra `style-x-preview.py run --installed-root RAIZ --release-assets ESPELHO --dual-output --language pt_BR`. Essa visualização não autoriza transações. Para a correção dos workspaces, exija `provider: installed ryoku-wm-hyprland`, `qmlBase: installed` e `hyprlandIntegration: installed` no relatório. Só com autorização de publicação use os mesmos argumentos do publicador acrescidos de `--publish --reuse DIR`.

## Revisão, autorização e configurações

O Prism mostra o manifesto verificado, as operações efetivas e a seleção opcional. O helper privilegiado revalida o topo, o digest do manifesto e o hash do plano. O hash cobre a versão instalada relevante e as escolhas. Os arquivos são conferidos por tamanho, SHA-256, assinatura Code-Zero e identidade interna. Sob o lock do ALPM, o helper só confirma os conjuntos exatos de instalação e remoção já revisados e conserva as verificações de dependência, conflitos, espaço e assinatura do Pacman. Não há banco de sincronização nem repositório remoto dentro da transação. O progresso distingue transferência, verificação, preparação e transação; não inventa porcentagem para a etapa de escrita.

Um pacote opcional sem substituições pendentes não aparece como atualização
se a versão já instalada for igual ou mais nova. O atualizador não faz
downgrade nem remove um pacote para forçar uma substituição incompatível.

Configurações do usuário são uma etapa separada, sem autenticação administrativa. O manifesto pode declarar migrações JSON em folhas conhecidas, mudanças de base entregues por `ryoku materialize` ou instruções manuais. A prévia informa o valor divergente como conflito, sem expor seu conteúdo no plano de pacotes. Uma escolha de configuração não autoriza instalar outros pacotes. Uma escolha opcional pode manter o estado anterior; uma obrigatória não é aplicada silenciosamente. A aplicação JSON revalida o estado aprovado, grava backup privado e preserva o resto do documento. Atalhos, overrides, regras Lua e preferências fora do escopo não são escritos pelo helper root. Arquivos de base que dependem da materialização são revisados separadamente porque `ryoku materialize` converge toda a árvore e reporta os forks preservados. Não apague uma personalização para resolver um conflito sem revisá-la. Finalize a ativação reiniciando a shell, não o compositor.

Uma materialização obrigatória continua pendente até a cópia em uso conferir
com o pacote. Confirmar a leitura não encerra a etapa. Depois de materializar
ou resolver um conflito manualmente, use **Verificar** no Prism para atualizar
o estado. Se o usuário saltar releases, o lote de destino precisa incluir as
operações e migrações ainda exigidas pela base mais antiga suportada.

Um estado pessoal ilegível impede revisar ou aplicar configurações, mas não
bloqueia a instalação de pacotes nem oculta uma recuperação disponível.
No Lab, `--resume` com `--release-assets` preserva os scripts e o registro
de materialização da instalação anterior para validar essa transição.
Migrações JSON usam os mesmos locks da shell e do Hub para não competir com
um salvamento em curso. Preferências cujo editor não tem um lock compartilhado,
como o perfil QML independente da Style-X, são tratadas como instruções
manuais, sem escrita automática.

## Falha e recuperação

- Rede, pacote adulterado, versão incompatível ou plano alterado antes da transação: corrija a causa e consulte novamente. Não use `--overwrite`, `--nodeps`, nem desative assinaturas.
- Após o início da transação, o journal em `/var/lib/code-zero/update-v2` conserva o plano e os arquivos verificados. **Recuperar** repete o mesmo plano sem consultar a rede nem pedir novamente o arquivo. No TTY: `sudo /usr/bin/code-zero-update recover`. O helper não apaga `db.lck` automaticamente; confirme que não há Pacman/ALPM ativo e revise `pacman -Dk` e `/var/log/pacman.log`.
- **Reverter** restaura os pacotes anteriores do ponto de retorno automático. No Prism: **Manutenção → Atualizações → Pacotes locais e recuperação**. No TTY: `code-zero-update local-status` mostra o digest; execute `sudo /usr/bin/code-zero-update rollback DIGEST`. A ferramenta independente abaixo continua disponível se o pacote restaurado não conhecer esses comandos.
- O backup cobre pacotes, não o sistema de arquivos inteiro: configurações pessoais ficam fora da transação, e o rollback não promete desfazer efeitos externos de hooks, danos no banco do Pacman ou gravações de outros programas. Não edite o journal. O manifesto oficial aceito impede recuo do canal e preserva a revisão posterior de configurações.

**Entrega pendente:** `release/repo/platform/1.0.0-1.json` reúne os quatro pacotes dos workspaces especiais. A entrega só deixa de ser pendente depois de homologar a transação e a ativação dos pacotes reais e obter autorização de publicação. O comportamento do toggle nativo do Hyprland 0.57.2 continua [pendente upstream](style-x-release-runbook.md#dp-2-prévia-do-código-e-do-pacote-exato).

## Pacotes locais

Em **Prism → Manutenção → Atualizações → Pacotes locais e recuperação**, use **Gerar pacote local** para escolher arquivos `.pkg.tar.zst`, escrever as notas e selecionar a saída. Use **Importar pacote** para revisar o tipo, a arquitetura, o assinante, a integridade, as notas e os pacotes a substituir. A consulta e a importação não dependem do GitHub. Só a operação de sistema pede autorização.

O arquivo `.czupdate` contém um manifesto assinado, os pacotes Pacman e suas assinaturas destacadas. Em cada destino, um administrador cadastra o certificado público aprovado após conferir a impressão digital completa por outro canal. Exemplo para desenvolvimento (use outra chave e `local.gpg` para pacotes locais):

```sh
gpg --export IMPRESSAO_DIGITAL > desenvolvimento.gpg
gpg --show-keys --fingerprint desenvolvimento.gpg
sudo install -d -o root -g root -m 0755 /etc/code-zero/update-keys
sudo install -o root -g root -m 0644 desenvolvimento.gpg /etc/code-zero/update-keys/development.gpg
```

Nenhuma chave local é adicionada ao Pacman ou ao chaveiro oficial. Confiar em uma chave de atualização permite instalar código de sistema assinado por ela: não confie no certificado fornecido pelo próprio pacote. O comando `code-zero-update local-pack --key IMPRESSAO_DIGITAL /caminho/hotfix.czupdate 'Notas' /caminho/pacote.pkg.tar.zst` também funciona num computador que só gera os arquivos, sem cadastrar a chave para instalações.

Pacotes locais e de desenvolvimento substituem pacotes próprios já instalados na **mesma versão Pacman**. Não removem componentes nem instalam dependências externas. A assinatura identifica a build separadamente; uma atualização oficial mais nova continua sendo oferecida. Se a build exigir outra base ou dependências novas, prepare a base compatível antes. O ALPM verifica dependências, conflitos e o conjunto exato de operações.

### Primeiro uso e backup de base

Use `/usr/bin/code-zero-update` onde o novo atualizador estiver instalado. Para uma instalação anterior, prepare a ferramenta independente a partir do SHA homologado; instale-a uma vez, **só com autorização administrativa**:

```sh
release/repo/stage-style-x-offline-tools.sh SHA "$PWD/local/offline-tools"
(cd local/offline-tools && sha256sum -c SHA256SUMS)
sudo install -d -o root -g root -m 0755 /usr/local/lib/code-zero-offline
sudo install -o root -g root -m 0755 local/offline-tools/{code-zero-update,alpm-transaction} /usr/local/lib/code-zero-offline/
sudo install -o root -g root -m 0644 local/offline-tools/{code_zero_platform,offline_update,update_history,user_config}.py /usr/local/lib/code-zero-offline/
```

Defina `helper=/usr/local/lib/code-zero-offline/code-zero-update` nesse primeiro uso e para recuperação independente. O administrador deve confiar no SHA revisado, não só nos hashes produzidos pelo próprio diretório. Depois de instalar a build, o Prism já usa o helper empacotado.

Se o atualizador não encontrar as cópias assinadas da versão instalada, traga o **lote oficial instalado** (manifesto, pacotes e assinaturas). Exporte a base sem baixar nada e registre-a no armazenamento de rollback. A instalação local não começa se não conseguir preservar a base exata.

```sh
"$helper" local-export-official /caminho/lote-assinado /caminho/base.czupdate
sudo "$helper" local-seed /caminho/base.czupdate
```

## Fluxo de desenvolvimento

1. Fixe o commit a testar. Tenha `makepkg`, `bubblewrap`, toolchain e pins/cache locais de Style X: `RYOKU_STYLE_X_INIR`, `RYOKU_STYLE_X_INIR_HUB` e `SRCDEST`. A compilação usa as receitas oficiais sem rede.
2. Gere uma vez com `CODE_ZERO_DEVELOPMENT_KEY=IMPRESSAO_DIGITAL release/repo/build-style-x-development.sh SHA release/repo/platform/1.0.9-5.json /caminho/teste.czupdate 'Resumo das mudanças'`. Passe o plano correspondente à base alvo. O padrão compila piloto e daemon; nomes explícitos ao final limitam a compilação.
3. No Lab, importe em **Pacotes locais** ou use `code-zero-update local-plan /caminho/teste.czupdate`. Guarde o `digest` da prévia. Valide instalação, reabertura da Shell e rollback usando esse mesmo arquivo.
4. Só depois de autorização explícita para o destino real, leve o **mesmo arquivo** e confira o digest homologado. O Prism pede autenticação apenas para instalar. Em automação, calcule `planDigest` no destino, pois ele depende do estado instalado:

   ```sh
   arquivo=/caminho/teste.czupdate
   plano=$("$helper" local-plan "$arquivo")
   printf '%s\n' "$plano" | jq '{mode,build,digest,compatible,operations}'
   test "$(jq -r .digest <<<"$plano")" = "$DIGEST_HOMOLOGADO"
   jq -e '.mode == "development" and .compatible' <<<"$plano" >/dev/null
   pkexec /usr/bin/code-zero-update local-install "$arquivo" "$DIGEST_HOMOLOGADO" "$(jq -r .planDigest <<<"$plano")"
   ```

   No primeiro uso, substitua `pkexec /usr/bin/code-zero-update` por `sudo "$helper"`.
5. Reinicie a Shell. Se ela não iniciar, entre por um TTY e use `local-status` e `rollback` no helper independente. Não recrie o `.czupdate` para repetir o teste ou instalar no destino.
