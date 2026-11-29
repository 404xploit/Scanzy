# Scanzy

Scanner de portas TCP em Bash, com interface gráfica em Python/KivyMD.

O Scanzy foi pensado para inventário de serviços e testes de segurança em ambientes próprios ou explicitamente autorizados.

## Funcionalidades

- Verificação de portas TCP usando Bash `/dev/tcp` ou Netcat.
- Portas individuais, listas separadas por vírgula e intervalos, por exemplo `22,80,443` ou `1-1024`.
- Limites validados para portas, timeout, paralelismo e atraso.
- Execução concorrente com limite configurável.
- Saída JSON serializada corretamente, sem mensagens de status misturadas no `stdout`.
- Identificação básica de serviços por número de porta.
- Captura opcional das primeiras linhas de um banner.
- Proxy SOCKS4, SOCKS5 ou HTTP por meio de `proxychains4`/`proxychains`.
- Interface gráfica com cancelamento e apresentação de erros do processo filho.

## Requisitos

- Bash 4.3 ou superior.
- `timeout` para o modo padrão com `/dev/tcp`.
- Netcat (`nc`) para `--force-netcat`, `--banner` ou `--proxy`.
- Python 3 para saída JSON e validação da URL de proxy.
- `proxychains4` ou `proxychains` somente quando a opção `--proxy` for usada.
- Kivy e KivyMD para a interface gráfica (instalados por `requirements.txt`).

## Uso via terminal

Torne o script executável:

```bash
chmod +x scanzy.sh
```

Exemplos:

```bash
# Portas padrão: 1-9999
./scanzy.sh 192.168.1.1

# Intervalo de portas e parâmetros de concorrência
./scanzy.sh example.com 20-80 --timeout 2 --parallel 20

# Lista explícita, JSON e captura de banner
./scanzy.sh example.com 80,443,8080 --json --banner

# Forçar Netcat e desabilitar o atraso aleatório
./scanzy.sh example.com 22,80,443 --force-netcat --delay 0

# Proxy local SOCKS5 (requer proxychains e Netcat)
./scanzy.sh example.com 80,443 --proxy socks5://127.0.0.1:9050
```

### Opções

| Opção | Descrição |
|---|---|
| `--timeout <seg>` | Timeout por conexão, de 1 a 60 segundos |
| `--parallel <N>` | Conexões simultâneas, de 1 a 128 |
| `--delay <ms>` | Atraso aleatório máximo por conexão, de 0 a 30000 ms |
| `--proxy <URL>` | Proxy SOCKS4, SOCKS5 ou HTTP |
| `--json` | Emite JSON válido em `stdout`; mensagens de status vão para `stderr` |
| `--force-netcat` | Usa Netcat em vez de Bash `/dev/tcp` |
| `--banner` | Tenta capturar as duas primeiras linhas do banner |
| `-h, --help` | Exibe a ajuda |

A URL do proxy não aceita credenciais embutidas, caminhos, query strings ou fragmentos. Configure autenticação diretamente no serviço de proxy quando necessário.

## Interface gráfica

A interface usa Kivy/KivyMD:

```bash
./setup.sh
./scanzy.sh --gui
```

O script de setup automatiza a instalação das dependências de sistema em distribuições Debian/Ubuntu e cria o ambiente virtual `.venv`.

## Testes

Execute os testes de regressão locais:

```bash
bash -n scanzy.sh setup.sh tests/test_scanzy.sh
bash tests/test_scanzy.sh
python3 -m py_compile gui/interfacekivymd.py
```

Os testes usam um Netcat simulado e um proxy local fictício; não fazem conexões externas.

## Uso responsável

Execute verificações somente em ativos que você possui ou para os quais recebeu autorização explícita. O atraso aleatório é apenas um controle de cadência; não representa anonimato nem garante evasão de mecanismos de detecção.

## Licença

MIT. Consulte o arquivo [LICENSE](LICENSE).

## Autor

**404xploit** — https://github.com/404xploit
