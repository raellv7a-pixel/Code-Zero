# Atualizações da plataforma Code-Zero

## Canal e compatibilidade

- O canal público ainda termina em `style-x-2.33.87-13`. A candidata `style-x-2.33.87-14` usa o manifesto v1 aceito pelo atualizador instalado: instala o atualizador novo e mantém o runtime e o supervisor da `-13`. `/latest` continua em `style-x-2.33.87-12`; instalações anteriores seguem `-12 → -13 → -14`. Não substitua arquivos ou manifestos já públicos.
- Releases da plataforma usam `code-zero-<versão>`, manifesto v2 e pré-release pública sem mudar `/latest`. O helper v1 nunca enxerga esse namespace. Só publique o primeiro lote v2 depois da ponte instalável e homologada. A numeração do canal é independente da versão do piloto e dos pacotes do desktop.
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
- Após o início da transação, o journal root em `/var/lib/code-zero/update-v2` conserva o manifesto e os arquivos verificados. **Recuperar** repete a transação registrada sem escolher uma candidata nova: `pkexec /usr/bin/code-zero-update recover` é a alternativa à tela. O helper não apaga `db.lck` automaticamente. Se houver lock residual, confirme com o administrador que não há Pacman/ALPM ativo e verifique `pacman -Dk` e `/var/log/pacman.log` antes de agir. O helper não promete rollback do filesystem, de scripts de instalação ou de hooks. Um banco ilegível ou versão local divergente exige reparo supervisionado com artefatos assinados.
- Uma cópia do manifesto da última transação concluída evita recuo do canal e permite aplicar suas configurações depois da instalação. Não edite o journal para avançar uma release.

**Entrega pendente:** `release/repo/platform/1.0.0-1.json` reúne os quatro pacotes dos workspaces especiais. A entrega só deixa de ser pendente depois de homologar a transação e a ativação dos pacotes reais e obter autorização de publicação. O comportamento do toggle nativo do Hyprland 0.57.2 continua [pendente upstream](style-x-release-runbook.md#dp-2-prévia-do-código-e-do-pacote-exato).
