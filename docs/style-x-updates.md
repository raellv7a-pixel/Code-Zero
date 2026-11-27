# Atualizações do Style-X

O [canal de releases do Code-Zero](https://github.com/raellv7a-pixel/Code-Zero/releases) distribui apenas `ryoku-style-x-pilot` para instalações do Code-Zero em Arch/CachyOS. O primeiro pacote recomendado para ativar o canal é `2.33.87-6` em `x86_64`; ele corrige permissões de arquivos do papel de parede do pacote inicial.

## Na shell

Abra **Configurações › Atualizações**. A página mostra a versão instalada, consulta o canal e apresenta as notas da versão assinada. Por padrão, a consulta é feita a cada hora e uma notificação dá acesso à mesma página. É possível mudar a frequência ou desativar os avisos sem mexer na configuração de atualização do sistema.

**Instalar atualização** solicita autorização do sistema e instala somente a versão exibida. Depois, **Reiniciar shell** aplica a nova interface sem logout e sem reiniciar o Hyprland. O canal não faz `pacman -Syu`, não baixa dependências ou scripts remotos e não altera `/etc/pacman.conf`, o repositório local `[ryoku]`, atalhos ou preferências. Outros pacotes seguem seu próprio fluxo. É normal a versão do piloto instalado ficar à frente da cópia no repositório local.

O primeiro pacote do canal deve ser instalado pelo mecanismo local confiável existente: versões anteriores não sabem consultar o novo canal. O Pacman precisa confiar na chave de release do Code-Zero. Em caso de problema com a interface, `ryoku-shell bar runtime embedded` volta à interface embutida; `ryoku-shell bar runtime pilot` reativa o Style-X. Para reverter o pacote, instale o arquivo e sua assinatura da release anterior usando o Pacman; o atualizador não faz downgrade.

## Para publicar

1. Desenvolva em `code-zero/shell`, rode `python3 release/repo/qa/style-x-preview.py run --upstream --language pt_BR` e aprove a revisão. Suba `pkgrel` em `release/repo/style-x-pilot/PKGBUILD` e registre o que mudou em um arquivo de notas UTF-8. As notas devem ser úteis também para quem pulou uma versão.
2. Faça commit somente das mudanças aprovadas. A publicação usa exatamente a revisão passada, não arquivos locais sem commit. Mantenha disponíveis os objetos Git de [iNiR](https://github.com/snowarch/iNiR/tree/8b5f92a763f02a39f9081675cca7abef5f6832f8) e [inir-hub](https://github.com/snowarch/inir-hub/tree/d3808141bf8eb714961bded9304d9392557692c4) fixados em `assemble-style-x.sh` (por padrão, `../iNiR` e `local/inir-hub`). A fonte deste pacote inclui esses pinos, os overlays deste fork e os componentes listados no [NOTICE](../NOTICE).
3. Prepare e assine o pacote. A revisão pode ser um SHA ou `HEAD`; use o SHA exibido ao reutilizar os artefatos:

   ```bash
   bash release/repo/publish-style-x.sh HEAD notas.txt
   ```

4. Depois da homologação do pacote, publique o mesmo lote:

   ```bash
   bash release/repo/publish-style-x.sh --publish --reuse DIRETORIO_DO_LOTE SHA_APROVADO notas.txt
   ```

   O comando envia apenas a revisão explícita para `code-zero/shell` no fork e cria a release `style-x-<versão>` no GitHub. Não altera `main` nem publica arquivos da árvore local. Uma correção após publicar exige um novo `pkgrel` e nova release, não substituir os arquivos existentes.

O empacotamento roda como usuário comum. O `gh` precisa ter acesso de escrita no fork, e o GnuPG usa a chave de fingerprint `E8837C21F19B66BCBE2101CB4953581BDC44A140`, no chaveiro dedicado `~/.local/share/code-zero/release-gnupg`. A chave privada fica fora do checkout e nunca vai para Actions ou GitHub. Autorize a assinatura no Pinentry. O cliente valida a chave pública embarcada, o manifesto, a identidade da release, a versão e o hash e a assinatura do pacote; o Pacman exige assinatura também na transação.
