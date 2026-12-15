# Lumos

Application photo iPhone en deux modes :

- **Vintage** : le charme des appareils argentiques et des vieux numériques, appliqué en direct dans le viseur.
- **Pro** : contrôle total de l'appareil, RAW / Apple ProRAW éditables sans perte dans Lightroom, et des scènes spécialisées (astro, nuit, portrait, paysage, sport, macro).

SwiftUI · AVFoundation · Core Image (Metal) · Vision · Accelerate — iOS 17 minimum, iPhone uniquement.

**Télécharger** : la dernière version est dans les [Releases](../../releases/latest), sous forme d'IPA non signée (voir « Installer sur l'iPhone sans Mac »).

---

## Mode Vintage

Chaque « pellicule » combine un rendu couleur (LUT 3D générée à partir d'un profil d'émulsion) et le caractère optique de l'appareil qui va avec. Les noms sont originaux, pour ne pas utiliser de marques déposées sur l'App Store.

| Pellicule | Inspiration | Caractère |
|---|---|---|
| Lumière 400 | négatif portrait | peaux douces, pastel, contraste bas |
| Soleil 200 | négatif grand public doré | jaunes chauds |
| Reportage 100 | négatif documentaire | couleurs retenues, tonalité dense |
| Diapo 50 | inversible saturée | verts et bleus profonds, paysage |
| Rétro 64 | inversible années 60 | rouges profonds, contraste riche |
| Ville 400 | négatif grand public | ombres vert-cyan |
| Ciné 250D | négatif cinéma lumière du jour | grande latitude, contraste doux |
| Néon 800T | négatif cinéma tungstène | nuit bleutée, halos rouges |
| Noir 400 | N&B de reportage | contrasté, grain marqué |
| Argent 100 | N&B fin | gris doux |
| Instant | instantané carré | couleurs passées, noirs laiteux |
| Mini | instantané de poche | frais, net |
| CCD 2004 | compact numérique années 2000 | couleurs franches, hautes lumières qui saturent |
| Jetable | appareil jetable | flash, vignettage, bords doux |
| Périmé | pellicule périmée | dominante magenta, noirs voilés |

**Effets** (tous sur GPU, identiques dans le viseur et sur la photo finale) :

- grain animé ;
- halo rouge (halation) et diffusion des hautes lumières ;
- vignettage optique et douceur des bords ;
- aberration chromatique ;
- fuites de lumière discrètes (Jetable et Périmé) ;
- date incrustée, désactivée par défaut.

**Formats** : 4:3, 3:2, 1:1, 5:4, 16:9 et panoramique 65:24.

**Cadres à l'enregistrement** :

- sans cadre ;
- liseré blanc fin ;
- instantané, avec un bas plus épais ;
- passe-partout ;
- fiche technique : marge blanche avec la pellicule, l'appareil, la focale, l'ouverture, la vitesse et l'ISO lus dans les EXIF.

L'option « Garder aussi sans cadre » enregistre les deux versions. Touchez la miniature pour changer de cadre après coup ou partager la photo.

L'icône photo, en bas à droite de l'écran Vintage, développe une image de votre photothèque avec la pellicule choisie.

> Vous pouvez remplacer le rendu d'une pellicule par une vraie LUT : ajoutez au projet un fichier `<id>.cube` de taille 33, par exemple `lumiere400.cube`.

## Mode Pro

**Réglages** : ISO, vitesse, correction d'exposition, mise au point manuelle (bouton ∞) et balance des blancs en kelvins avec préréglages.

- Chaque réglage peut rester en **AUTO**.
- ISO fixé et vitesse auto donne une **priorité ISO** ; vitesse fixée et ISO auto donne une **priorité vitesse**. Une boucle de régulation suit la mesure de la cellule.
- **Objectifs** : 0,5× / 1× / téléobjectif (appareils physiques), avec pincement pour zoomer.
- **Formats** :
  - HEIF ;
  - RAW (DNG) ;
  - RAW+HEIF, couplés dans une même photo.
- **ProRAW et définition** : Apple ProRAW ou RAW natif du capteur, en 12, 24 ou 48 Mpx selon l'iPhone.
- **Modes d'entraînement** :
  - vue par vue ;
  - rafale (maintenir le déclencheur) ;
  - bracketing −/0/+ (±1, ±2 ou ±3 IL) ;
  - empilement ;
  - retardateur 2, 3 ou 10 s.
- **Aides** : histogramme RVB, surlignage de netteté (focus peaking), zébras, grille des tiers, niveau électronique (horizon et à-plat).

### Scènes

| Scène | Ce que fait Lumos |
|---|---|
| **Astro** | Trépied indispensable. Format capteur autorisant la pose la plus longue, mise au point à l'infini, ISO élevé, balance 4200 K, retardateur 3 s. Les 20 poses RAW sont **empilées directement sur les données du capteur** puis réinjectées dans un vrai DNG : le bruit est divisé par environ √20. Option « Traînées » (mode éclaircir) pour les filés d'étoiles. |
| **Nuit** | À main levée : 8 poses RAW au 1/8 s, **alignées** (estimation pyramidale du décalage, par pas de 2 px pour respecter la matrice de Bayer) puis moyennées en un DNG. |
| **Portrait** | Téléobjectif (ou 2× sur le capteur principal), RAW+HEIF. Une version avec **arrière-plan flou** est ajoutée : détourage du sujet par Vision, puis flou à rayon variable (léger, moyen ou fort). |
| **Paysage** | ISO minimal (priorité ISO), définition maximale, RAW, grille et niveau, retardateur 2 s. Passez en bracketing pour fusionner en HDR dans Lightroom. |
| **Sport** | Vitesse plafonnée à 1/1000 s en automatique, autofocus continu, rafale. |
| **Macro** | Ultra grand-angle en mise au point rapprochée, recadré 2×, surlignage de netteté. |

### Workflow Lightroom (édition sans perte)

1. Choisissez **RAW** (ou RAW+HEIF) dans le menu du format, en haut de l'écran Pro.
2. Les DNG arrivent dans Photos. Dans Lightroom mobile : **Ajouter des photos › Depuis Pellicule**. Lightroom reconnaît le DNG, avec toute la latitude du RAW : balance des blancs, hautes lumières, ombres, profils.
3. Pour les bracketings : sélectionnez les 3 DNG puis **Fusion HDR**.
4. Les DNG empilés (astro/nuit) s'éditent comme n'importe quel RAW. Le nombre de poses est noté dans le commentaire EXIF.

**ProRAW ou RAW natif ?**

- **ProRAW** (iPhone 12 Pro et ultérieurs) intègre le traitement multi-image d'Apple (Smart HDR, Deep Fusion). Il offre la meilleure qualité « directe » et jusqu'à 48 Mpx.
- **RAW natif (Bayer)** contient les données brutes du capteur, sans aucun traitement. Il est plus bruité, mais c'est la matière première de l'empilement astro/nuit.

### Limites matérielles à connaître

- L'ouverture des iPhone est **fixe** : pas de réglage de diaphragme. Le flou d'arrière-plan du mode Portrait est donc synthétique.
- La pose la plus longue est limitée par iOS, à environ 1 s selon le modèle. C'est pourquoi l'astro empile plusieurs poses.
- Le mode Nuit d'Apple n'est pas accessible aux autres apps. Lumos le remplace par son propre empilement RAW.

---

## Développement

```
Lumos.xcodeproj
Lumos/
  App/CameraModel.swift          état central, scènes, flux de capture et d'enregistrement
  Camera/                        AVFoundation : session, objectifs, réglages, RAW, bracketing, rafale, empilement
  Imaging/                       Core Image : pellicules (LUT), effets, cadres, empilement RAW, portrait, aides de visée
  Library/PhotoLibrary.swift     enregistrement HEIF / DNG dans Photos
  Sensors/LevelMonitor.swift     niveau électronique
  UI/                            SwiftUI : écrans Vintage, Pro, revue, composants
scripts/                         icône, extraction des erreurs de compilation
```

### Compiler sans Mac : GitHub Actions

Chaque `push` compile l'app sur un Mac de GitHub (`.github/workflows/ios-build.yml`). Les erreurs de compilation apparaissent dans l'onglet **Actions** et sous forme d'annotations sur le commit. Une archive **`Lumos-unsigned.ipa`**, non signée, est jointe à chaque compilation réussie : vous la trouverez dans la section *Artifacts* de la page de la compilation.

Pour publier une version : mettez à jour `MARKETING_VERSION` dans le projet et écrivez les notes dans `.github/releases/vX.Y.Z.md`. Ensuite, sur GitHub, **Releases → Draft a new release**, créez le tag `vX.Y.Z` sur `main` et publiez, en laissant la description vide. La compilation lancée par la publication reprend les notes du fichier et joint `Lumos-vX.Y.Z-unsigned.ipa` à la release.

### Installer sur l'iPhone sans Mac

Deux options :

1. **Sideloadly ou AltStore depuis un PC Windows** :
   - prenez l'IPA non signée de la dernière release (ou d'une compilation GitHub Actions) ;
   - ces outils la signent avec votre identifiant Apple gratuit ;
   - l'app fonctionne alors 7 jours, puis doit être réinstallée.
2. **TestFlight**, recommandé pour un usage durable et pour publier :
   - nécessite le programme Apple Developer (99 €/an) ;
   - la signature et l'envoi vers TestFlight peuvent être ajoutés au workflow GitHub Actions, avec un certificat et une clé d'API App Store Connect stockés en secrets du dépôt ;
   - aucun Mac n'est nécessaire.

Avant toute signature, remplacez l'identifiant `com.example.lumos` (`PRODUCT_BUNDLE_IDENTIFIER` dans `Lumos.xcodeproj/project.pbxproj`) par le vôtre.

### Ajuster les pellicules

Les profils sont dans `Lumos/Imaging/FilmLook.swift`. `ColorProfile` décrit chaque émulsion :

- exposition ;
- température et teinte ;
- mélangeur de couches ;
- saturation, gamma par couche, contraste ;
- épaule des hautes lumières et noirs relevés ;
- virage des ombres et des hautes lumières.

Les effets (`grain`, `halation`, `vignette`…) sont réglés par pellicule.
