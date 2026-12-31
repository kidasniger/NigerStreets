# Export Web (navigateur) — Niger Streets

Le jeu tourne dans le navigateur (WebAssembly + WebGL 2, renderer GL Compatibility).
Le build Web est généré dans le dossier **`web/`** à la racine du projet, séparé du dossier Android `build/`.

## Fichiers concernés

| Fichier | Rôle |
| --- | --- |
| `export_presets.cfg` → preset `Web` | Export vers `web/index.html`, `include_filter="*.json,*.bin"`, threads désactivés, textures ETC2/ASTC |
| `web/` | Dossier de sortie du build (contenu ignoré par git, seuls `.gdignore` et `.nojekyll` sont versionnés) |
| `.github/workflows/web.yml` | Export automatique + déploiement GitHub Pages à chaque push sur `main` |
| `scripts/export_web.sh` | Export local en une commande |
| `scripts/update_checker.gd` | Vérification de mise à jour APK désactivée sur Web |

## Export local

Prérequis : **Godot 4.7.2** et les **templates d'export 4.7.2** (même version que la CI Android).

```bash
GODOT_BIN=/chemin/vers/Godot_v4.7.2-stable_linux.x86_64 scripts/export_web.sh
# ou, si `godot` 4.7.2 est dans le PATH :
scripts/export_web.sh
```

Le script lance `--import` puis `--export-release "Web"` et écrit le site dans `web/` :

```
web/index.html
web/index.js
web/index.wasm          (~39 Mo)
web/index.pck           (~47 Mo, ressources + 4 394 tuiles .bin)
web/index.audio.worklet.js
web/index.audio.position.worklet.js
web/index.icon.png, index.apple-touch-icon.png, index.png
```

Test local :

```bash
python3 -m http.server 8080 --directory web
# → http://localhost:8080/
```

## Hébergement : GitHub Pages (automatique, GitHub uniquement)

Le workflow `.github/workflows/web.yml` se déclenche à chaque push sur `main` (ou manuellement via *Run workflow*) :

1. installe Godot 4.7.2 + les templates Web (mis en cache) ;
2. importe le projet et exporte le preset `Web` dans `web/` ;
3. publie `web/` sur GitHub Pages via les actions officielles (`configure-pages`, `upload-pages-artifact`, `deploy-pages`).

**À faire une seule fois** dans le dépôt GitHub : *Settings → Pages → Build and deployment → Source = **GitHub Actions***.

URL publique : `https://<compte>.github.io/<dépôt>/`.

Aucun autre service n'est nécessaire : GitHub Pages sert directement `index.html`, `index.js`, `index.wasm`, `index.pck`, etc. Aucun en-tête spécial non plus : les threads sont désactivés dans le preset Web, donc pas besoin de `SharedArrayBuffer` ni des en-têtes COOP/COEP (que GitHub Pages ne permet pas de définir).

Remarques GitHub Pages : le site doit faire moins de 1 Go (ici ~84 Mo), et Pages est gratuit pour les dépôts **publics** (pour un dépôt privé, il faut un compte GitHub payant).

## Points d'attention

- **Tuiles `.bin`** : ne jamais remettre de fichier `.gdignore` dans `assets/data/tiles/`. Godot ignore alors complètement le dossier lors de l'export, même avec `include_filter="*.json,*.bin"` (les bâtiments et routes OSM disparaissent du jeu). Ce `.gdignore` a été retiré : l'export Android en profite aussi.
- **Textures ETC2** : les `.import` du projet ne contiennent que le format ETC2/ASTC (cache d'import mobile). Le preset Web est donc réglé sur `for_desktop=false` / `for_mobile=true` (ETC2 est natif en WebGL 2). Avec `for_desktop=true`, les textures 3D échouent au chargement (`No loader found for resource`).
- **Threads** : `variant/thread_support=false`. Le streaming des tuiles (`WorkerThreadPool`) tourne sur le thread principal ; il peut y avoir de brefs micro-freezes au chargement des tuiles, mais le jeu fonctionne partout sans configuration serveur.
- **Mises à jour** : sur Web, `UpdateChecker` ne contacte pas l'API GitHub et le bouton « Rechercher les mises à jour » répond « La version Web est toujours à jour. ».
- **Sauvegardes** : `user://settings.cfg` et `user://story.cfg` passent par IndexedDB (perdues en navigation privée).
- **Entrées** : clavier/souris (capture de la souris via pointer lock) sur ordinateur ; contrôles tactiles prévus pour mobile, à valider sur un vrai téléphone.
- **Audio** : le premier clic/touche sur le splash débloque l'audio du navigateur.
- **Poids** : ~84 Mo non compressés (wasm ~38 Mo, pck ~46 Mo) ; GitHub Pages sert les fichiers en gzip automatiquement.
