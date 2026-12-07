# QbtBar

Petite app macOS de barre de menus qui affiche la vitesse de transfert d'un serveur
[qBittorrent](https://www.qbittorrent.org/) distant, à la manière de la barre d'état de son interface web.

```
↓ 3 · 2,4 Mio/s (12,41 Gio)   ↑ 5 · 310,2 Kio/s (2,62 Gio)   ⏱ 12 min
```

- **↓ / ↑** : nombre de torrents en réception / en émission, vitesse, et entre parenthèses le total de la session.
- **⏱** : temps restant du téléchargement qui finira le premier.
- Actualisation toutes les 2 secondes.

Un clic ouvre un menu avec :

- réception et émission détaillées ;
- espace libre, IP externe, nœuds DHT, état de la connexion, limites de vitesse alternatives ;
- les téléchargements en cours (nom, %, ETA, vitesse) ;
- **Ouvrir qBittorrent dans le navigateur** (⌘O) ;
- afficher ou masquer le nombre de transferts actifs, l'ETA et les totaux ; ouverture au démarrage.

## Téléchargement

**[Télécharger QbtBar pour Mac](https://github.com/xaviervitali/QbtBar/releases/latest/download/QbtBar.zip)** (macOS 13 ou plus récent, Apple Silicon et Intel).

L'app n'est pas notarisée par Apple, donc macOS bloque sa première ouverture. Deux façons de l'installer :

- **En une commande** (rien à autoriser ensuite) :

  ```bash
  curl -sL https://github.com/xaviervitali/QbtBar/releases/latest/download/QbtBar.zip -o /tmp/QbtBar.zip && ditto -x -k /tmp/QbtBar.zip /Applications && open /Applications/QbtBar.app
  ```

- **Depuis le navigateur** : décompressez le zip, glissez QbtBar dans Applications et ouvrez-la. macOS refuse :
  allez dans **Réglages Système → Confidentialité et sécurité**, puis cliquez sur **Ouvrir quand même** en face de QbtBar.

## Compiler depuis les sources

Prérequis : macOS 13 ou plus récent, et les outils en ligne de commande Xcode (`xcode-select --install`).

```bash
./build.sh
cp -R QbtBar.app /Applications/
open /Applications/QbtBar.app
```

## Configuration

Au premier lancement, QbtBar crée `~/Library/Application Support/QbtBar/config.json` :

```json
{
  "host": "localhost",
  "port": 8080,
  "https": false,
  "username": "admin",
  "password": "",
  "refreshSeconds": 2
}
```

Modifiez-le via **Modifier la configuration…** dans le menu, puis **Recharger la configuration**.
Le fichier est en lecture seule pour votre utilisateur (`chmod 600`).

Si l'app MMqBt est installée, ses réglages de connexion sont repris automatiquement au premier lancement.

## Fonctionnement

Une seule source Swift (`main.swift`) avec AppKit, sans dépendance. L'app utilise l'API Web de qBittorrent (v2) :

- `auth/login` : authentification, avec le cookie de session gardé en mémoire et une reconnexion automatique quand il expire ;
- `transfer/info` : vitesses, totaux, DHT, IP externe ;
- `torrents/info?filter=downloading` : téléchargements en cours et ETA ;
- `sync/maindata` : espace libre et limites, interrogé moins souvent.

## Licence

MIT
