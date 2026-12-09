# Launchpad Clássico

Lançador nativo para macOS inspirado no Launchpad do Sequoia, com grade em tela cheia, busca, páginas e pastas. Versão **1.3**.

## Baixar e instalar

1. Abra **Releases** neste repositório e escolha a versão **v1.3**.
2. Baixe `Launchpad-Classico-v1.3-macos-arm64.zip`.
3. Descompacte e arraste **Launchpad Clássico.app** para a pasta **Aplicativos**.
4. Abra o aplicativo. Para mantê-lo no Dock, clique com o botão direito no ícone e escolha **Opções → Manter no Dock**.

A compilação disponível é para **Macs com Apple Silicon** (M1 ou posterior) e macOS 14 ou posterior. Foi testada no macOS Tahoe 26.6.2. O repositório e os downloads são públicos; não é necessário entrar no GitHub para baixar o aplicativo. O repositório original é mantido pelo proprietário, sem colaboradores com acesso de escrita. Outras pessoas podem consultar o código, criar cópias próprias (forks) e sugerir alterações por pull requests, que dependem de aprovação do proprietário.

O aplicativo usa assinatura local e ainda não é notarizado pela Apple. Após um download, o macOS pode solicitar autorização para abrir. Consulte as [orientações da Apple](https://support.apple.com/en-us/102445); não é necessário desativar as proteções do sistema.

## Como usar

- **Control + Option + L:** abre ou fecha o lançador enquanto ele estiver em execução.
- **Busca:** digite o nome de um aplicativo; Enter abre o resultado.
- **Páginas:** arraste uma área vazia para os lados, use dois dedos no trackpad ou clique nos pontos inferiores.
- **Criar uma pasta:** arraste um app sobre outro, aguarde a prévia animada e solte.
- **Mover entre páginas:** mantenha um ícone na borda esquerda ou direita por cerca de meio segundo, sem soltar o mouse.
- **Renomear uma pasta:** clique no nome na grade ou no título da pasta aberta. Enter salva; Esc cancela.
- **Command + R:** atualiza a lista de aplicativos instalados.
- **Esc:** cancela a edição, limpa a busca, volta da pasta ou fecha o lançador, conforme o contexto.

Em telas ultralargas de aproximadamente 49 polegadas, o app amplia a grade. Na resolução 5120 × 1440, são 16 colunas e 5 linhas: até 80 aplicativos por página. Os outros monitores mantêm o padrão de grade anterior.

## Recuperar após formatar o Mac

Baixe novamente o ZIP na seção Releases e instale em Aplicativos. O código-fonte também permanece neste repositório para futuras alterações ou recompilação.

A organização pessoal dos apps não faz parte do instalador nem deste repositório. Para preservá-la, faça um backup separado do arquivo:

```text
~/Library/Application Support/LaunchpadClassico/layout.json
```

Depois de reinstalar os aplicativos, encerre o Launchpad e restaure esse arquivo no mesmo local. Na próxima abertura, ele concilia a organização com os apps encontrados no Mac.

## Compilar a partir do código

Requer as ferramentas de desenvolvimento da Apple com um compilador Swift compatível. No Terminal, dentro da pasta do projeto:

```sh
zsh compilar.command
```

O script cria `Launchpad Clássico.app` na pasta atual e aplica uma assinatura local. A compilação usa o destino `arm64-apple-macos14.0`.

O executável também contém verificações de modelo e de interface usadas no desenvolvimento:

```sh
'Launchpad Clássico.app/Contents/MacOS/LaunchpadClassico' --self-test
'Launchpad Clássico.app/Contents/MacOS/LaunchpadClassico' --ui-test
```

A verificação de interface abre uma janela e usa uma organização temporária, sem substituir a configuração pessoal.

## Limites desta versão

É uma recriação independente. O gesto original de pinça do trackpad, o modo de edição com ícones tremendo e a exclusão de aplicativos pela grade não estão incluídos.
