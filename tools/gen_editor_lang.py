# Generates src/editor/lang/editor.nlf from the table below. Run: python tools/gen_editor_lang.py
# Columns: English (the key), es, pt, fr, de.
T = r'''
Error|Error|Erro|Erreur|Fehler
Warning|Aviso|Aviso|Avertissement|Warnung
Tip|Consejo|Dica|Astuce|Tipp
Note|Nota|Nota|Note|Hinweis
cannot read %s|no se puede leer %s|não foi possível ler %s|impossible de lire %s|%s kann nicht gelesen werden
Saved %s|Guardado %s|Salvo %s|%s enregistré|%s gespeichert
ERROR: could not save %s|ERROR: no se pudo guardar %s|ERRO: não foi possível salvar %s|ERREUR : impossible d'enregistrer %s|FEHLER: %s konnte nicht gespeichert werden
Open a script from Files or the Inspector (Script > Edit).|Abre un script desde Archivos o el Inspector (Script > Edit).|Abra um script em Arquivos ou no Inspetor (Script > Edit).|Ouvrez un script depuis Fichiers ou l'Inspecteur (Script > Edit).|Öffne ein Skript über Dateien oder den Inspektor (Script > Edit).
checking soon...|comprobando...|verificando...|vérification...|Prüfung gleich...
No problems|Sin problemas|Sem problemas|Aucun problème|Keine Probleme
Replaced %d occurrences|Reemplazadas %d coincidencias|%d ocorrências substituídas|%d occurrences remplacées|%d Treffer ersetzt
no results|sin resultados|sem resultados|aucun résultat|keine Treffer
%d found|%d encontradas|%d encontradas|%d trouvées|%d gefunden
Replace|Reemplazar|Substituir|Remplacer|Ersetzen
Replace all|Reemplazar todo|Substituir tudo|Tout remplacer|Alle ersetzen
unsaved changes|cambios sin guardar|alterações não salvas|modifications non enregistrées|ungespeicherte Änderungen
Opened %s|Abierto %s|%s aberto|%s ouvert|%s geöffnet
%s already exists|%s ya existe|%s já existe|%s existe déjà|%s existiert bereits
Main scene = %s|Escena principal = %s|Cena principal = %s|Scène principale = %s|Hauptszene = %s
Edited %s|Editado %s|%s editado|%s modifié|%s bearbeitet
undo failed: %s|no se pudo deshacer: %s|falha ao desfazer: %s|échec de l'annulation : %s|Rückgängig fehlgeschlagen: %s
Undo|Deshacer|Desfazer|Annuler|Rückgängig
Redo|Rehacer|Refazer|Rétablir|Wiederholen
Added %s under '%s'|Añadido %s dentro de '%s'|%s adicionado dentro de '%s'|%s ajouté sous '%s'|%s unter '%s' hinzugefügt
Deleted %s|Eliminado %s|%s excluído|%s supprimé|%s gelöscht
Duplicated %s|Duplicado %s|%s duplicado|%s dupliqué|%s dupliziert
Reordered %s|Reordenado %s|%s reordenado|%s réordonné|%s neu angeordnet
%s is now a child of '%s'|%s ahora es hijo de '%s'|%s agora é filho de '%s'|%s est maintenant un enfant de '%s'|%s ist jetzt ein Kind von '%s'
%s moved out of '%s'|%s salió de '%s'|%s saiu de '%s'|%s sorti de '%s'|%s aus '%s' herausgeholt
cannot open %s|no se puede abrir %s|não foi possível abrir %s|impossible d'ouvrir %s|%s kann nicht geöffnet werden
cannot create log file|no se puede crear el archivo de registro|não foi possível criar o arquivo de log|impossible de créer le fichier journal|Logdatei kann nicht erstellt werden
cannot start the game|no se puede iniciar el juego|não foi possível iniciar o jogo|impossible de lancer le jeu|Spiel kann nicht gestartet werden
Playing %s|Jugando %s|Jogando %s|Lecture de %s|%s läuft
Game stopped|Juego detenido|Jogo parado|Jeu arrêté|Spiel gestoppt
Game paused|Juego en pausa|Jogo pausado|Jeu en pause|Spiel pausiert
Game resumed|Juego reanudado|Jogo retomado|Jeu repris|Spiel fortgesetzt
cannot create export log|no se puede crear el registro de exportación|não foi possível criar o log de exportação|impossible de créer le journal d'export|Exportprotokoll kann nicht erstellt werden
cannot start the exporter|no se puede iniciar el exportador|não foi possível iniciar o exportador|impossible de lancer l'exportateur|Exporter kann nicht gestartet werden
Exported for %s (see Output)|Exportado para %s (ver Salida)|Exportado para %s (veja Saída)|Exporté pour %s (voir Sortie)|Für %s exportiert (siehe Ausgabe)
Export for %s FAILED (see Output)|La exportación para %s FALLÓ (ver Salida)|A exportação para %s FALHOU (veja Saída)|L'export pour %s a ÉCHOUÉ (voir Sortie)|Export für %s FEHLGESCHLAGEN (siehe Ausgabe)
Dragged %s %s %s|Arrastrado %s %s %s|Arrastado %s %s %s|Déplacé %s %s %s|Gezogen %s %s %s
Nothing yet. Adding, deleting, moving, rotating or renaming nodes shows up here.|Aún nada. Aquí aparecerá cuando añadas, borres, muevas, rotes o renombres nodos.|Ainda nada. Aqui aparecerá quando você adicionar, apagar, mover, girar ou renomear nós.|Rien pour l'instant. L'ajout, la suppression, le déplacement, la rotation ou le renommage de nœuds apparaît ici.|Noch nichts. Hinzufügen, Löschen, Verschieben, Drehen oder Umbenennen von Knoten erscheint hier.
Moved %s along %s to (%.2f, %.2f, %.2f)|Movido %s a lo largo de %s a (%.2f, %.2f, %.2f)|%s movido ao longo de %s para (%.2f, %.2f, %.2f)|%s déplacé le long de %s vers (%.2f, %.2f, %.2f)|%s entlang %s nach (%.2f, %.2f, %.2f) bewegt
Rotated %s around %s to (%.1f, %.1f, %.1f) deg|Rotado %s alrededor de %s a (%.1f, %.1f, %.1f) grados|%s girado em torno de %s para (%.1f, %.1f, %.1f) graus|%s pivoté autour de %s à (%.1f, %.1f, %.1f) degrés|%s um %s auf (%.1f, %.1f, %.1f) Grad gedreht
Scaled %s along %s to (%.2f, %.2f, %.2f)|Escalado %s a lo largo de %s a (%.2f, %.2f, %.2f)|%s escalado ao longo de %s para (%.2f, %.2f, %.2f)|%s mis à l'échelle le long de %s à (%.2f, %.2f, %.2f)|%s entlang %s auf (%.2f, %.2f, %.2f) skaliert
Core|Núcleo|Núcleo|Base|Kern
Visual|Visual|Visual|Visuel|Visuell
Physics|Física|Física|Physique|Physik
Touch controls|Controles táctiles|Controles de toque|Commandes tactiles|Touch-Steuerung
File|Archivo|Arquivo|Fichier|Datei
Edit|Editar|Editar|Édition|Bearbeiten
Node|Nodo|Nó|Nœud|Knoten
Run|Ejecutar|Executar|Exécuter|Ausführen
Project|Proyecto|Projeto|Projet|Projekt
View|Ver|Exibir|Affichage|Ansicht
Play scene (F5)|Jugar escena (F5)|Jogar cena (F5)|Lancer la scène (F5)|Szene starten (F5)
Resume|Reanudar|Retomar|Reprendre|Fortsetzen
Pause|Pausa|Pausar|Pause|Pause
Stop|Detener|Parar|Arrêter|Stopp
Paused|En pausa|Pausado|En pause|Pausiert
Running|En marcha|Em execução|En cours|Läuft
New scene...|Nueva escena...|Nova cena...|Nouvelle scène...|Neue Szene...
Save|Guardar|Salvar|Enregistrer|Speichern
Back to the project list|Volver al listado de proyectos|Voltar à lista de projetos|Retour à la liste des projets|Zurück zur Projektliste
EXPORT (needs templates: nuvia templates install)|EXPORTAR (necesita plantillas: nuvia templates install)|EXPORTAR (requer modelos: nuvia templates install)|EXPORTER (nécessite des modèles : nuvia templates install)|EXPORT (benötigt Vorlagen: nuvia templates install)
Export for %s|Exportar para %s|Exportar para %s|Exporter pour %s|Exportieren für %s
Quit|Salir|Sair|Quitter|Beenden
Duplicate|Duplicar|Duplicar|Dupliquer|Duplizieren
Delete node|Eliminar nodo|Excluir nó|Supprimer le nœud|Knoten löschen
Del|Supr|Del|Suppr|Entf
Move up|Subir|Mover para cima|Monter|Nach oben
Move down|Bajar|Mover para baixo|Descendre|Nach unten
Make child of previous|Hacer hijo del anterior|Tornar filho do anterior|Faire enfant du précédent|Zum Kind des Vorherigen machen
Move out of parent|Sacar del padre|Tirar do pai|Sortir du parent|Aus dem Elternknoten holen
Play scene|Jugar escena|Jogar cena|Lancer la scène|Szene starten
Project settings...|Ajustes del proyecto...|Configurações do projeto...|Paramètres du projet...|Projekteinstellungen...
Make this the game's first scene|Usar como primera escena del juego|Usar como primeira cena do jogo|Définir comme première scène du jeu|Als erste Szene des Spiels festlegen
Rescan the project's files|Volver a leer los archivos del proyecto|Reler os arquivos do projeto|Relire les fichiers du projet|Projektdateien neu einlesen
UI SIZE|TAMAÑO DE LA INTERFAZ|TAMANHO DA INTERFACE|TAILLE DE L'INTERFACE|GRÖSSE DER OBERFLÄCHE
   (current)|   (actual)|   (atual)|   (actuel)|   (aktuell)
Bigger|Más grande|Maior|Plus grand|Größer
Smaller|Más pequeño|Menor|Plus petit|Kleiner
Reset to 100%|Restablecer al 100%|Restaurar para 100%|Revenir à 100 %|Auf 100 % zurücksetzen
LANGUAGE|IDIOMA|IDIOMA|LANGUE|SPRACHE
Automatic (device language)|Automático (idioma del equipo)|Automático (idioma do dispositivo)|Automatique (langue de l'appareil)|Automatisch (Gerätesprache)
Scene file name:|Nombre del archivo de escena:|Nome do arquivo da cena:|Nom du fichier de scène :|Name der Szenendatei:
Create|Crear|Criar|Créer|Erstellen
Unsaved changes in this scene.|Cambios sin guardar en esta escena.|Alterações não salvas nesta cena.|Modifications non enregistrées dans cette scène.|Ungespeicherte Änderungen in dieser Szene.
Discard|Descartar|Descartar|Abandonner|Verwerfen
Cancel|Cancelar|Cancelar|Annuler|Abbrechen
No scene open|Ninguna escena abierta|Nenhuma cena aberta|Aucune scène ouverte|Keine Szene geöffnet
Add node|Añadir nodo|Adicionar nó|Ajouter un nœud|Knoten hinzufügen
Duplicate (Ctrl+D)|Duplicar (Ctrl+D)|Duplicar (Ctrl+D)|Dupliquer (Ctrl+D)|Duplizieren (Strg+D)
Delete (Del)|Eliminar (Supr)|Excluir (Del)|Supprimer (Suppr)|Löschen (Entf)
Filter nodes...|Filtrar nodos...|Filtrar nós...|Filtrer les nœuds...|Knoten filtern...
Hide in the editor and the game|Ocultar en el editor y en el juego|Ocultar no editor e no jogo|Masquer dans l'éditeur et dans le jeu|Im Editor und im Spiel ausblenden
Show|Mostrar|Mostrar|Afficher|Anzeigen
Showed|Mostrado|Mostrado|Affiché|Eingeblendet
Hid|Ocultado|Ocultado|Masqué|Ausgeblendet
Open %s|Abrir %s|Abrir %s|Ouvrir %s|%s öffnen
Refresh file list|Actualizar lista de archivos|Atualizar lista de arquivos|Actualiser la liste des fichiers|Dateiliste aktualisieren
Collapse all folders|Contraer todas las carpetas|Recolher todas as pastas|Réduire tous les dossiers|Alle Ordner einklappen
%d files|%d archivos|%d arquivos|%d fichiers|%d Dateien
Select a Sprite2D first to assign %s|Selecciona primero un Sprite2D para asignar %s|Selecione um Sprite2D primeiro para atribuir %s|Sélectionnez d'abord un Sprite2D pour assigner %s|Wähle zuerst einen Sprite2D, um %s zuzuweisen
Select a Label first to assign %s|Selecciona primero un Label para asignar %s|Selecione um Label primeiro para atribuir %s|Sélectionnez d'abord un Label pour assigner %s|Wähle zuerst ein Label, um %s zuzuweisen
Output|Salida|Saída|Sortie|Ausgabe
Problems %d|Problemas %d|Problemas %d|Problèmes %d|Probleme %d
Events %d|Eventos %d|Eventos %d|Événements %d|Ereignisse %d
Clear|Limpiar|Limpar|Effacer|Leeren
Open a script to see its problems.|Abre un script para ver sus problemas.|Abra um script para ver os problemas.|Ouvrez un script pour voir ses problèmes.|Öffne ein Skript, um dessen Probleme zu sehen.
No problems found in the open script.|No hay problemas en el script abierto.|Nenhum problema no script aberto.|Aucun problème dans le script ouvert.|Keine Probleme im geöffneten Skript.
Play (F5) runs the game from its main scene (F6: only the open scene); its output appears here.|Jugar (F5) ejecuta el juego desde su escena principal (F6: solo la escena abierta); su salida aparece aquí.|Jogar (F5) executa o jogo a partir da cena principal (F6: só a cena aberta); a saída aparece aqui.|Lancer (F5) exécute le jeu depuis sa scène principale (F6 : seulement la scène ouverte) ; sa sortie apparaît ici.|Starten (F5) führt das Spiel von der Hauptszene aus (F6: nur die offene Szene); die Ausgabe erscheint hier.
Nothing selected|Nada seleccionado|Nada selecionado|Rien de sélectionné|Nichts ausgewählt
Name|Nombre|Nome|Nom|Name
Type|Tipo|Tipo|Type|Typ
Visible|Visible|Visível|Visible|Sichtbar
While paused|En pausa|Em pausa|En pause|Bei Pause
Transform|Transformación|Transformação|Transformation|Transformation
Position|Posición|Posição|Position|Position
Rotation|Rotación|Rotação|Rotation|Rotation
%.1f deg|%.1f grados|%.1f graus|%.1f degrés|%.1f Grad
Scale|Escala|Escala|Échelle|Skalierung
Z index|Índice Z|Índice Z|Indice Z|Z-Index
Physics 2D|Física 2D|Física 2D|Physique 2D|Physik 2D
Body|Cuerpo|Corpo|Corps|Körper
%s  (click: next)|%s  (clic: siguiente)|%s  (clique: próximo)|%s  (clic : suivant)|%s  (Klick: nächste)
Shape|Forma|Forma|Forme|Form
Mass|Masa|Massa|Masse|Masse
Friction|Fricción|Atrito|Frottement|Reibung
Bounce|Rebote|Quique|Rebond|Abprall
Collision layers|Capas de colisión|Camadas de colisão|Couches de collision|Kollisionsebenen
Layer (what I am)|Capa (lo que soy)|Camada (o que sou)|Couche (ce que je suis)|Ebene (was ich bin)
Mask (what I detect)|Máscara (lo que detecto)|Máscara (o que detecto)|Masque (ce que je détecte)|Maske (was ich erkenne)
Mask (what I hit)|Máscara (lo que golpeo)|Máscara (o que atinjo)|Masque (ce que je touche)|Maske (was ich treffe)
Transform 3D|Transformación 3D|Transformação 3D|Transformation 3D|Transformation 3D
Size|Tamaño|Tamanho|Taille|Größe
Radius|Radio|Raio|Rayon|Radius
Height|Altura|Altura|Hauteur|Höhe
Gravity|Gravedad|Gravidade|Gravité|Schwerkraft
Max slope|Pendiente máx.|Inclinação máx.|Pente max.|Max. Steigung
%.0f deg|%.0f grados|%.0f graus|%.0f degrés|%.0f Grad
Near|Cerca|Perto|Proche|Nah
Far|Lejos|Longe|Loin|Fern
Energy|Energía|Energia|Énergie|Energie
Bands|Bandas|Faixas|Bandes|Stufen
The sun shines along its -Z. Bands 0 = smooth, 3-5 = soft toon.|El sol brilla a lo largo de su -Z. Bandas 0 = suave, 3-5 = toon suave.|O sol brilha ao longo do seu -Z. Faixas 0 = suave, 3-5 = toon suave.|Le soleil brille le long de son -Z. Bandes 0 = lisse, 3-5 = toon doux.|Die Sonne scheint entlang ihres -Z. Stufen 0 = glatt, 3-5 = sanftes Toon.
Top|Arriba|Topo|Haut|Oben
Bottom|Abajo|Base|Bas|Unten
Ambient|Ambiente|Ambiente|Ambiance|Umgebung
Fog|Niebla|Névoa|Brouillard|Nebel
Texture|Textura|Textura|Texture|Textur
texture not found: %s|textura no encontrada: %s|textura não encontrada: %s|texture introuvable : %s|Textur nicht gefunden: %s
(Enter to apply, or click an image in Files)|(Enter para aplicar, o clic en una imagen en Archivos)|(Enter para aplicar, ou clique numa imagem em Arquivos)|(Entrée pour appliquer, ou cliquez sur une image dans Fichiers)|(Enter zum Anwenden oder Klick auf ein Bild in Dateien)
Centered|Centrado|Centralizado|Centré|Zentriert
Modulate|Modular|Modular|Moduler|Modulieren
Tileset|Conjunto de tiles|Conjunto de tiles|Jeu de tuiles|Tileset
Tile size|Tamaño del tile|Tamanho do tile|Taille de tuile|Tile-Größe
Solid ids|IDs sólidos|IDs sólidos|IDs solides|Feste IDs
Paint tile|Pintar tile|Pintar tile|Peindre une tuile|Tile malen
Paint tool (B): click = place, Shift+click = erase|Herramienta pintar (B): clic = colocar, Mayús+clic = borrar|Ferramenta pintar (B): clique = colocar, Shift+clique = apagar|Outil peinture (B) : clic = placer, Maj+clic = effacer|Malwerkzeug (B): Klick = setzen, Umschalt+Klick = löschen
Tiles: %d   Tileset columns: %d|Tiles: %d   Columnas del tileset: %d|Tiles: %d   Colunas do tileset: %d|Tuiles : %d   Colonnes du jeu de tuiles : %d|Tiles: %d   Tileset-Spalten: %d
H frames|Frames H|Quadros H|Images H|H-Frames
V frames|Frames V|Quadros V|Images V|V-Frames
Frame|Frame|Quadro|Image|Frame
Anims|Animaciones|Animações|Animations|Animationen
(name:from-to, ... then Enter)|(nombre:desde-hasta, ... y Enter)|(nome:de-até, ... e Enter)|(nom:de-à, ... puis Entrée)|(Name:von-bis, ... dann Enter)
Body a|Cuerpo a|Corpo a|Corps a|Körper a
Body b|Cuerpo b|Corpo b|Corps b|Körper b
a moves, b = what it hangs from (empty = world). Enter applies|a se mueve, b = de lo que cuelga (vacío = mundo). Enter aplica|a se move, b = onde está preso (vazio = mundo). Enter aplica|a bouge, b = ce qui le retient (vide = monde). Entrée applique|a bewegt sich, b = woran es hängt (leer = Welt). Enter wendet an
Collide|Colisionar|Colidir|Collision|Kollidieren
Limit|Límite|Limite|Limite|Grenze
Motor|Motor|Motor|Moteur|Motor
Motor max|Motor máx.|Motor máx.|Moteur max|Motor max.
Length|Longitud|Comprimento|Longueur|Länge
Hertz|Hertz|Hertz|Hertz|Hertz
Damping|Amortiguación|Amortecimento|Amortissement|Dämpfung
Text|Texto|Texto|Texte|Text
Action|Acción|Ação|Action|Aktion
Screen-space control. Action: Enter to apply|Control en pantalla. Acción: Enter para aplicar|Controle de tela. Ação: Enter para aplicar|Commande à l'écran. Action : Entrée pour appliquer|Bildschirmsteuerung. Aktion: Enter zum Anwenden
Deadzone|Zona muerta|Zona morta|Zone morte|Totzone
Actions|Acciones|Ações|Actions|Aktionen
Actions: left,right,up,down + Enter|Acciones: izquierda,derecha,arriba,abajo + Enter|Ações: esquerda,direita,cima,baixo + Enter|Actions : gauche,droite,haut,bas + Entrée|Aktionen: links,rechts,oben,unten + Enter
Zoom|Zoom|Zoom|Zoom|Zoom
Font|Fuente|Fonte|Police|Schrift
Font size|Tamaño de fuente|Tamanho da fonte|Taille de police|Schriftgröße
Align|Alinear|Alinhar|Aligner|Ausrichten
Left|Izquierda|Esquerda|Gauche|Links
Center|Centro|Centro|Centre|Mitte
Right|Derecha|Direita|Droite|Rechts
Box size|Tamaño de caja|Tamanho da caixa|Taille de la boîte|Boxgröße
Translate|Traducir|Traduzir|Traduire|Übersetzen
Script|Script|Script|Script|Skript
Path|Ruta|Caminho|Chemin|Pfad
Set|Fijar|Definir|Définir|Setzen
Ext|Ext|Ext|Ext|Ext
script not found: %s (use Create)|script no encontrado: %s (usa Create)|script não encontrado: %s (use Create)|script introuvable : %s (utilisez Create)|Skript nicht gefunden: %s (Create verwenden)
script attached: %s|script adjuntado: %s|script anexado: %s|script attaché : %s|Skript angehängt: %s
cannot create %s|no se puede crear %s|não foi possível criar %s|impossible de créer %s|%s kann nicht erstellt werden
Hand: only moves the view, never edits (Q)|Mano: solo mueve la vista, nunca edita (Q)|Mão: só move a vista, nunca edita (Q)|Main : déplace seulement la vue, ne modifie jamais (Q)|Hand: bewegt nur die Ansicht, ändert nie etwas (Q)
Move (W)|Mover (W)|Mover (W)|Déplacer (W)|Verschieben (W)
Rotate (E)|Rotar (E)|Girar (E)|Pivoter (E)|Drehen (E)
Scale (R)|Escalar (R)|Escalar (R)|Mettre à l'échelle (R)|Skalieren (R)
Paint tiles (B)|Pintar tiles (B)|Pintar tiles (B)|Peindre des tuiles (B)|Tiles malen (B)
Fit view (F)|Encuadrar vista (F)|Enquadrar vista (F)|Ajuster la vue (F)|Ansicht einpassen (F)
Hand: left-drag orbits, Shift+drag pans; never edits (Q)|Mano: arrastrar con el izquierdo orbita, Mayús+arrastrar desplaza; nunca edita (Q)|Mão: arrastar com o esquerdo orbita, Shift+arrastar move; nunca edita (Q)|Main : glisser à gauche = orbite, Maj+glisser = panoramique ; ne modifie jamais (Q)|Hand: Linksziehen kreist, Umschalt+Ziehen verschiebt; bearbeitet nie (Q)
Move along an axis (W)|Mover a lo largo de un eje (W)|Mover ao longo de um eixo (W)|Déplacer le long d'un axe (W)|Entlang einer Achse verschieben (W)
Rotate around an axis (E)|Rotar alrededor de un eje (E)|Girar em torno de um eixo (E)|Pivoter autour d'un axe (E)|Um eine Achse drehen (E)
Scale along an axis (R)|Escalar a lo largo de un eje (R)|Escalar ao longo de um eixo (R)|Mettre à l'échelle le long d'un axe (R)|Entlang einer Achse skalieren (R)
Reset camera (F)|Restablecer cámara (F)|Restaurar câmera (F)|Réinitialiser la caméra (F)|Kamera zurücksetzen (F)
Save (Ctrl+S)|Guardar (Ctrl+S)|Salvar (Ctrl+S)|Enregistrer (Ctrl+S)|Speichern (Strg+S)
Project settings saved (project.nuvia)|Ajustes del proyecto guardados (project.nuvia)|Configurações do projeto salvas (project.nuvia)|Paramètres du projet enregistrés (project.nuvia)|Projekteinstellungen gespeichert (project.nuvia)
Project settings saved|Ajustes del proyecto guardados|Configurações do projeto salvas|Paramètres du projet enregistrés|Projekteinstellungen gespeichert
ERROR: could not write project.nuvia|ERROR: no se pudo escribir project.nuvia|ERRO: não foi possível gravar project.nuvia|ERREUR : impossible d'écrire project.nuvia|FEHLER: project.nuvia konnte nicht geschrieben werden
Project settings|Ajustes del proyecto|Configurações do projeto|Paramètres du projet|Projekteinstellungen
Saved in project.nuvia. Drag the number fields, or double-click to type.|Se guarda en project.nuvia. Arrastra los campos numéricos, o haz doble clic para escribir.|Salvo em project.nuvia. Arraste os campos numéricos, ou dê dois cliques para digitar.|Enregistré dans project.nuvia. Faites glisser les champs numériques, ou double-cliquez pour saisir.|Gespeichert in project.nuvia. Zahlenfelder ziehen oder doppelklicken zum Tippen.
Main scene|Escena principal|Cena principal|Scène principale|Hauptszene
WINDOW / GAME SIZE|VENTANA / TAMAÑO DEL JUEGO|JANELA / TAMANHO DO JOGO|FENÊTRE / TAILLE DU JEU|FENSTER / SPIELGRÖSSE
Width x Height|Ancho x Alto|Largura x Altura|Largeur x Hauteur|Breite x Höhe
Orientation|Orientación|Orientação|Orientation|Ausrichtung
PERFORMANCE / RENDER|RENDIMIENTO / RENDER|DESEMPENHO / RENDER|PERFORMANCE / RENDU|LEISTUNG / RENDERING
Max FPS (0=off)|FPS máx. (0=sin límite)|FPS máx. (0=sem limite)|FPS max (0=illimité)|Max. FPS (0=aus)
3D renderer|Render 3D|Renderizador 3D|Rendu 3D|3D-Renderer
3D resolution|Resolución 3D|Resolução 3D|Résolution 3D|3D-Auflösung
3D smooth edges|Bordes suaves 3D|Bordas suaves 3D|Bords lissés 3D|3D-Kantenglättung
Icon (png)|Icono (png)|Ícone (png)|Icône (png)|Symbol (png)
Android package|Paquete de Android|Pacote Android|Paquet Android|Android-Paket
Version|Versión|Versão|Version|Version
Version code|Código de versión|Código da versão|Code de version|Versionscode
LANGUAGES|IDIOMAS|IDIOMAS|LANGUES|SPRACHEN
Translation files|Archivos de traducción|Arquivos de tradução|Fichiers de traduction|Übersetzungsdateien
Default language|Idioma por defecto|Idioma padrão|Langue par défaut|Standardsprache
Fallback language|Idioma de respaldo|Idioma de reserva|Langue de secours|Ersatzsprache
Apply|Aplicar|Aplicar|Appliquer|Übernehmen
Apply & close|Aplicar y cerrar|Aplicar e fechar|Appliquer et fermer|Übernehmen & schließen
UI scale %d%%|Escala de la interfaz %d%%|Escala da interface %d%%|Échelle de l'interface %d %%|UI-Skalierung %d %%
Moved %s to (%.0f, %.0f)|Movido %s a (%.0f, %.0f)|%s movido para (%.0f, %.0f)|%s déplacé vers (%.0f, %.0f)|%s nach (%.0f, %.0f) bewegt
Rotated %s to %.1f deg|Rotado %s a %.1f grados|%s girado para %.1f graus|%s pivoté à %.1f degrés|%s auf %.1f Grad gedreht
Scaled %s to (%.2f, %.2f)|Escalado %s a (%.2f, %.2f)|%s escalado para (%.2f, %.2f)|%s mis à l'échelle à (%.2f, %.2f)|%s auf (%.2f, %.2f) skaliert
never opened|nunca abierto|nunca aberto|jamais ouvert|nie geöffnet
just now|ahora mismo|agora mesmo|à l'instant|gerade eben
%d min ago|hace %d min|há %d min|il y a %d min|vor %d Min.
%d h ago|hace %d h|há %d h|il y a %d h|vor %d Std.
%d days ago|hace %d días|há %d dias|il y a %d jours|vor %d Tagen
%d months ago|hace %d meses|há %d meses|il y a %d mois|vor %d Monaten
Welcome|Bienvenido|Bem-vindo|Bienvenue|Willkommen
version %s  -  pick a project or create one|versión %s  -  elige un proyecto o crea uno|versão %s  -  escolha um projeto ou crie um|version %s  -  choisissez un projet ou créez-en un|Version %s  -  Projekt wählen oder erstellen
Open path|Abrir ruta|Abrir caminho|Ouvrir un chemin|Pfad öffnen
Open|Abrir|Abrir|Ouvrir|Öffnen
That folder has no project.nuvia|Esa carpeta no tiene project.nuvia|Essa pasta não tem project.nuvia|Ce dossier n'a pas de project.nuvia|Dieser Ordner hat keine project.nuvia
New|Nuevo|Novo|Nouveau|Neu
Give the project a name|Ponle un nombre al proyecto|Dê um nome ao projeto|Donnez un nom au projet|Gib dem Projekt einen Namen
Could not run the project creator|No se pudo ejecutar el creador de proyectos|Não foi possível executar o criador de projetos|Impossible d'exécuter le créateur de projet|Projekt-Ersteller konnte nicht gestartet werden
Could not create the project (does the folder already exist?)|No se pudo crear el proyecto (¿ya existe la carpeta?)|Não foi possível criar o projeto (a pasta já existe?)|Impossible de créer le projet (le dossier existe-t-il déjà ?)|Projekt konnte nicht erstellt werden (existiert der Ordner schon?)
in|en|em|dans|in
Search|Buscar|Buscar|Rechercher|Suchen
No projects yet. Create one above, or open a folder that has a project.nuvia.|Aún no hay proyectos. Crea uno arriba, o abre una carpeta con un project.nuvia.|Ainda não há projetos. Crie um acima, ou abra uma pasta com project.nuvia.|Pas encore de projet. Créez-en un ci-dessus, ou ouvrez un dossier contenant un project.nuvia.|Noch keine Projekte. Erstelle oben eines oder öffne einen Ordner mit project.nuvia.
No project matches the search.|Ningún proyecto coincide con la búsqueda.|Nenhum projeto corresponde à busca.|Aucun projet ne correspond à la recherche.|Kein Projekt entspricht der Suche.
folder missing|carpeta no encontrada|pasta não encontrada|dossier introuvable|Ordner fehlt
Unpin|Desfijar|Desafixar|Détacher|Lösen
Pin|Fijar|Fixar|Épingler|Anheften
Remove|Quitar|Remover|Retirer|Entfernen
Removed '%s' from the list (its files were not touched)|'%s' quitado de la lista (sus archivos no se tocaron)|'%s' removido da lista (os arquivos não foram tocados)|'%s' retiré de la liste (ses fichiers n'ont pas été touchés)|'%s' aus der Liste entfernt (Dateien unberührt)
Delete|Eliminar|Excluir|Supprimer|Löschen
Deleted '%s' from disk|'%s' eliminado del disco|'%s' excluído do disco|'%s' supprimé du disque|'%s' von der Festplatte gelöscht
Click Delete again to erase the whole project folder from disk. This cannot be undone.|Pulsa Eliminar otra vez para borrar toda la carpeta del proyecto del disco. No se puede deshacer.|Clique em Excluir de novo para apagar toda a pasta do projeto do disco. Não pode ser desfeito.|Cliquez de nouveau sur Supprimer pour effacer tout le dossier du projet du disque. Irréversible.|Klicke erneut auf Löschen, um den ganzen Projektordner von der Festplatte zu entfernen. Das kann nicht rückgängig gemacht werden.
Could not start the editor|No se pudo iniciar el editor|Não foi possível iniciar o editor|Impossible de lancer l'éditeur|Editor konnte nicht gestartet werden
SCENE|ESCENA|CENA|SCÈNE|SZENE
FILES|ARCHIVOS|ARQUIVOS|FICHIERS|DATEIEN
INSPECTOR|INSPECTOR|INSPETOR|INSPECTEUR|INSPEKTOR
CONSOLE|CONSOLA|CONSOLE|CONSOLE|KONSOLE
EXPORT|EXPORTAR|EXPORTAR|EXPORT|EXPORT
into|dentro de|dentro de|dans|in
before|antes de|antes de|avant|vor
after|después de|depois de|après|nach
%d of %d|%d de %d|%d de %d|%d sur %d|%d von %d
A .nlf file is a table of texts: one block per text, one line per language. It is plain text.|Un archivo .nlf es una tabla de textos: un bloque por texto, una línea por idioma. Es texto plano.|Um arquivo .nlf é uma tabela de textos: um bloco por texto, uma linha por idioma. É texto simples.|Un fichier .nlf est un tableau de textes : un bloc par texte, une ligne par langue. C'est du texte brut.|Eine .nlf-Datei ist eine Tabelle von Texten: ein Block pro Text, eine Zeile pro Sprache. Sie ist reiner Text.
Add key|Añadir clave|Adicionar chave|Ajouter clé|Schlüssel +
Add language|Añadir idioma|Adicionar idioma|Ajouter langue|Sprache +
Added language '%s'|Idioma '%s' añadido|Idioma '%s' adicionado|Langue '%s' ajoutée|Sprache '%s' hinzugefügt
Added text '%s'|Texto '%s' añadido|Texto '%s' adicionado|Texte '%s' ajouté|Text '%s' hinzugefügt
Click a cell to edit it. Empty cells are tinted red.|Haz clic en una celda para editarla. Las celdas vacías se ven en rojo.|Clique numa célula para editá-la. As células vazias ficam em vermelho.|Cliquez sur une cellule pour la modifier. Les cellules vides sont en rouge.|Klicke auf eine Zelle, um sie zu bearbeiten. Leere Zellen sind rot.
Create lang/game.nlf|Crear lang/game.nlf|Criar lang/game.nlf|Créer lang/game.nlf|lang/game.nlf erstellen
Created %s|Creado %s|Criado %s|%s créé|%s erstellt
Delete text|Borrar texto|Apagar texto|Supprimer le texte|Text löschen
Key|Clave|Chave|Clé|Schlüssel
Languages|Idiomas|Idiomas|Langues|Sprachen
No text matches.|Ningún texto coincide.|Nenhum texto corresponde.|Aucun texte ne correspond.|Kein Text passt.
No texts yet. Type a key above and press Add key.|Aún no hay textos. Escribe una clave arriba y pulsa Añadir clave.|Ainda não há textos. Digite uma chave acima e clique em Adicionar chave.|Aucun texte. Saisissez une clé ci-dessus et cliquez sur Ajouter clé.|Noch keine Texte. Gib oben einen Schlüssel ein und drücke Schlüssel +.
Plural forms|Formas plurales|Formas plurais|Formes plurielles|Pluralformen
Preview language|Idioma de vista previa|Idioma de pré-visualização|Langue d'aperçu|Vorschausprache
Reload|Recargar|Recarregar|Recharger|Neu laden
Renamed text '%s'|Texto '%s' renombrado|Texto '%s' renomeado|Texte '%s' renommé|Text '%s' umbenannt
Search keys and texts...|Buscar claves y textos...|Buscar chaves e textos...|Rechercher clés et textes...|Schlüssel und Texte suchen...
Show only missing|Solo los que faltan|Só os que faltam|Seulement les manquants|Nur fehlende
This project has no translation file yet.|Este proyecto aún no tiene archivo de traducciones.|Este projeto ainda não tem arquivo de traduções.|Ce projet n'a pas encore de fichier de traductions.|Dieses Projekt hat noch keine Übersetzungsdatei.
Sure?|¿Seguro?|Certeza?|Sûr ?|Sicher?
Add child node...|Añadir nodo hijo...|Adicionar nó filho...|Ajouter un nœud enfant...|Kindknoten hinzufügen...
Add node|Añadir nodo|Adicionar nó|Ajouter un nœud|Knoten hinzufügen
New node...|Nuevo nodo...|Novo nó...|Nouveau nœud...|Neuer Knoten...
Add to favorites|Añadir a favoritos|Adicionar aos favoritos|Ajouter aux favoris|Zu Favoriten hinzufügen
Remove from favorites|Quitar de favoritos|Remover dos favoritos|Retirer des favoris|Aus Favoriten entfernen
Attach new script...|Adjuntar script nuevo...|Anexar novo script...|Attacher un nouveau script...|Neues Skript anhängen...
Detach script|Quitar script|Remover script|Détacher le script|Skript lösen
Create node|Crear nodo|Criar nó|Créer le nœud|Knoten erstellen
Delete node|Eliminar nodo|Excluir nó|Supprimer le nœud|Knoten löschen
Delete folder|Eliminar carpeta|Excluir pasta|Supprimer le dossier|Ordner löschen
Delete|Eliminar|Excluir|Supprimer|Löschen
Delete %s? This cannot be undone.|¿Eliminar %s? No se puede deshacer.|Excluir %s? Isto não pode ser desfeito.|Supprimer %s ? Action irréversible.|%s löschen? Das kann nicht rückgängig gemacht werden.
Delete folder %s and its %d files? This cannot be undone.|¿Eliminar la carpeta %s y sus %d archivos? No se puede deshacer.|Excluir a pasta %s e seus %d arquivos? Isto não pode ser desfeito.|Supprimer le dossier %s et ses %d fichiers ? Action irréversible.|Ordner %s und seine %d Dateien löschen? Das kann nicht rückgängig gemacht werden.
Enter = create, Esc = close, star = favorite|Enter = crear, Esc = cerrar, estrella = favorito|Enter = criar, Esc = fechar, estrela = favorito|Entrée = créer, Échap = fermer, étoile = favori|Enter = erstellen, Esc = schließen, Stern = Favorit
Favorites|Favoritos|Favoritos|Favoris|Favoriten
FAVORITES AND RECENT|FAVORITOS Y RECIENTES|FAVORITOS E RECENTES|FAVORIS ET RÉCENTS|FAVORITEN UND ZULETZT
Recent|Recientes|Recentes|Récents|Zuletzt
Results|Resultados|Resultados|Résultats|Ergebnisse
Search nodes...|Buscar nodos...|Buscar nós...|Rechercher des nœuds...|Knoten suchen...
No node matches.|Ningún nodo coincide.|Nenhum nó corresponde.|Aucun nœud ne correspond.|Kein Knoten passt.
New node under: %s|Nuevo nodo dentro de: %s|Novo nó dentro de: %s|Nouveau nœud sous : %s|Neuer Knoten unter: %s
In .nscn files: [%s] Name|En archivos .nscn: [%s] Nombre|Em arquivos .nscn: [%s] Nome|Dans les fichiers .nscn : [%s] Nom|In .nscn-Dateien: [%s] Name
Make child of previous|Hacer hijo del anterior|Tornar filho do anterior|Devenir enfant du précédent|Zum Kind des vorherigen machen
Move out of parent|Sacar del padre|Tirar do pai|Sortir du parent|Aus dem Elternknoten heraus
New folder here...|Nueva carpeta aquí...|Nova pasta aqui...|Nouveau dossier ici...|Neuer Ordner hier...
New folder...|Nueva carpeta...|Nova pasta...|Nouveau dossier...|Neuer Ordner...
New scene here...|Nueva escena aquí...|Nova cena aqui...|Nouvelle scène ici...|Neue Szene hier...
New script here...|Nuevo script aquí...|Novo script aqui...|Nouveau script ici...|Neues Skript hier...
New script...|Nuevo script...|Novo script...|Nouveau script...|Neues Skript...
Open %s|Abrir %s|Abrir %s|Ouvrir %s|%s öffnen
Open|Abrir|Abrir|Ouvrir|Öffnen
Rename|Renombrar|Renomear|Renommer|Umbenennen
Show in the system|Mostrar en el sistema|Mostrar no sistema|Afficher dans le système|Im System anzeigen
New folder|Nueva carpeta|Nova pasta|Nouveau dossier|Neuer Ordner
New script|Nuevo script|Novo script|Nouveau script|Neues Skript
New scene|Nueva escena|Nova cena|Nouvelle scène|Neue Szene
Rename node|Renombrar nodo|Renomear nó|Renommer le nœud|Knoten umbenennen
New script for this node|Nuevo script para este nodo|Novo script para este nó|Nouveau script pour ce nœud|Neues Skript für diesen Knoten
Folder name|Nombre de la carpeta|Nome da pasta|Nom du dossier|Ordnername
Script name (.ks is added)|Nombre del script (se añade .ks)|Nome do script (.ks é adicionado)|Nom du script (.ks est ajouté)|Skriptname (.ks wird angehängt)
Scene name (.nscn is added)|Nombre de la escena (se añade .nscn)|Nome da cena (.nscn é adicionado)|Nom de la scène (.nscn est ajouté)|Szenenname (.nscn wird angehängt)
New name|Nuevo nombre|Novo nome|Nouveau nom|Neuer Name
Node name|Nombre del nodo|Nome do nó|Nom du nœud|Knotenname
OK|Aceptar|OK|OK|OK
Core|Núcleo|Núcleo|Base|Kern
Visual|Visual|Visual|Visuel|Visuell
Physics|Física|Física|Physique|Physik
Touch controls|Controles táctiles|Controles de toque|Contrôles tactiles|Touch-Steuerung
The simplest node: no position, no drawing. Use it to group other nodes or to hold a script with game logic.|El nodo más simple: sin posición ni dibujo. Sirve para agrupar otros nodos o para llevar un script con la lógica del juego.|O nó mais simples: sem posição nem desenho. Serve para agrupar outros nós ou guardar um script com a lógica do jogo.|Le nœud le plus simple : sans position ni dessin. Il sert à regrouper d'autres nœuds ou à porter un script de logique de jeu.|Der einfachste Knoten: ohne Position und Zeichnung. Zum Gruppieren anderer Knoten oder für ein Skript mit Spiellogik.
A node with a 2D position, rotation, scale and z-index. Parent of everything that lives in the 2D world.|Un nodo con posición, rotación, escala e índice Z en 2D. Padre de todo lo que vive en el mundo 2D.|Um nó com posição, rotação, escala e índice Z em 2D. Pai de tudo o que vive no mundo 2D.|Un nœud avec position, rotation, échelle et indice Z en 2D. Parent de tout ce qui vit dans le monde 2D.|Ein Knoten mit 2D-Position, Drehung, Skalierung und Z-Index. Elternknoten von allem in der 2D-Welt.
Draws a PNG image at its position. Set 'texture' in the inspector or drop an image from the Files panel.|Dibuja una imagen PNG en su posición. Pon la 'texture' en el inspector o elige una imagen en el panel de Archivos.|Desenha uma imagem PNG na sua posição. Defina a 'texture' no inspetor ou escolha uma imagem no painel de Arquivos.|Dessine une image PNG à sa position. Définissez 'texture' dans l'inspecteur ou choisissez une image dans le panneau Fichiers.|Zeichnet ein PNG-Bild an seiner Position. 'texture' im Inspektor setzen oder ein Bild im Dateien-Panel wählen.
A sprite that plays frame animations (sheets cut into frames). Great for characters, coins and effects.|Un sprite que reproduce animaciones por cuadros (hojas cortadas en frames). Ideal para personajes, monedas y efectos.|Um sprite que reproduz animações por quadros (folhas cortadas em frames). Ótimo para personagens, moedas e efeitos.|Un sprite qui joue des animations image par image (feuilles découpées). Idéal pour personnages, pièces et effets.|Ein Sprite, der Bildanimationen abspielt (in Frames geschnittene Sheets). Ideal für Figuren, Münzen und Effekte.
A flat coloured rectangle. Perfect for prototypes, backgrounds, health bars and panels.|Un rectángulo de color plano. Perfecto para prototipos, fondos, barras de vida y paneles.|Um retângulo de cor plana. Perfeito para protótipos, fundos, barras de vida e painéis.|Un rectangle de couleur unie. Parfait pour prototypes, arrière-plans, barres de vie et panneaux.|Ein einfarbiges Rechteck. Perfekt für Prototypen, Hintergründe, Lebensbalken und Panels.
Draws text. Its text is translated automatically if you use language files. Supports TTF fonts.|Dibuja texto. Se traduce solo si usas archivos de idioma. Admite fuentes TTF.|Desenha texto. É traduzido sozinho se você usar arquivos de idioma. Aceita fontes TTF.|Affiche du texte. Il est traduit automatiquement si vous utilisez des fichiers de langue. Polices TTF prises en charge.|Zeichnet Text. Wird automatisch übersetzt, wenn Sprachdateien verwendet werden. Unterstützt TTF-Schriften.
A grid of tiles painted with the Paint tool. Can mark tiles as solid for collisions.|Una cuadrícula de baldosas pintadas con la herramienta Pintar. Puede marcar baldosas como sólidas para colisiones.|Uma grade de blocos pintados com a ferramenta Pintar. Pode marcar blocos como sólidos para colisões.|Une grille de tuiles peintes avec l'outil Peindre. Peut marquer des tuiles comme solides pour les collisions.|Ein Raster aus Kacheln, gemalt mit dem Malwerkzeug. Kacheln können für Kollisionen fest sein.
Decides which part of the 2D world is visible. Follows its parent and can zoom.|Decide qué parte del mundo 2D se ve. Sigue a su padre y puede hacer zoom.|Decide qual parte do mundo 2D é visível. Segue o pai e pode dar zoom.|Décide quelle partie du monde 2D est visible. Suit son parent et peut zoomer.|Bestimmt, welcher Teil der 2D-Welt sichtbar ist. Folgt seinem Elternknoten und kann zoomen.
A zone that detects bodies entering or leaving (signals body_entered / body_exited). Coins, triggers, hazards.|Una zona que detecta cuerpos al entrar o salir (señales body_entered / body_exited). Monedas, disparadores, peligros.|Uma zona que detecta corpos entrando ou saindo (sinais body_entered / body_exited). Moedas, gatilhos, perigos.|Une zone qui détecte les corps qui entrent ou sortent (signaux body_entered / body_exited). Pièces, déclencheurs, dangers.|Ein Bereich, der eintretende oder austretende Körper erkennt (Signale body_entered / body_exited). Münzen, Auslöser, Gefahren.
Connects two 3D bodies: hinge, ball, spring, rope, slider or weld.|Une dos cuerpos 3D: bisagra, rótula, muelle, cuerda, corredera o soldadura.|Une dois corpos 3D: dobradiça, esfera, mola, corda, corrediça ou solda.|Relie deux corps 3D : charnière, rotule, ressort, corde, glissière ou soudure.|Verbindet zwei 3D-Körper: Scharnier, Kugelgelenk, Feder, Seil, Schiene oder feste Verbindung.
Connects two bodies (hinge, spring, rope...) using Box2D joints.|Une dos cuerpos (bisagra, muelle, cuerda...) con juntas de Box2D.|Une dois corpos (dobradiça, mola, corda...) com juntas do Box2D.|Relie deux corps (charnière, ressort, corde...) avec des joints Box2D.|Verbindet zwei Körper (Scharnier, Feder, Seil ...) mit Box2D-Gelenken.
A node with a 3D position, rotation and scale. Parent of everything in the 3D world.|Un nodo con posición, rotación y escala en 3D. Padre de todo lo del mundo 3D.|Um nó com posição, rotação e escala em 3D. Pai de tudo no mundo 3D.|Un nœud avec position, rotation et échelle en 3D. Parent de tout dans le monde 3D.|Ein Knoten mit 3D-Position, Drehung und Skalierung. Elternknoten von allem in der 3D-Welt.
A 3D shape (box, sphere, cylinder, cone...) with a colour. Can be solid for physics.|Una forma 3D (caja, esfera, cilindro, cono...) con color. Puede ser sólida para la física.|Uma forma 3D (caixa, esfera, cilindro, cone...) com cor. Pode ser sólida para a física.|Une forme 3D (cube, sphère, cylindre, cône...) colorée. Peut être solide pour la physique.|Eine 3D-Form (Quader, Kugel, Zylinder, Kegel ...) mit Farbe. Kann für die Physik fest sein.
A 3D character controller: walks, jumps and slides along floors and walls using Jolt physics.|Un controlador de personaje 3D: camina, salta y se desliza por suelos y paredes con la física Jolt.|Um controlador de personagem 3D: anda, pula e desliza por chãos e paredes com a física Jolt.|Un contrôleur de personnage 3D : marche, saute et glisse sur sols et murs grâce à la physique Jolt.|Ein 3D-Figurencontroller: läuft, springt und gleitet mit Jolt-Physik an Böden und Wänden entlang.
The point of view of the 3D world: position, direction and field of view.|El punto de vista del mundo 3D: posición, dirección y campo de visión.|O ponto de vista do mundo 3D: posição, direção e campo de visão.|Le point de vue du monde 3D : position, direction et champ de vision.|Der Blickpunkt der 3D-Welt: Position, Richtung und Sichtfeld.
A lamp: lights what is around it, up to its range.|Una lámpara: ilumina lo que tiene alrededor, hasta su alcance.|Uma lâmpada: ilumina o que está à volta, até o seu alcance.|Une lampe : éclaire ce qui l’entoure, jusqu’à sa portée.|Eine Lampe: beleuchtet ihre Umgebung bis zu ihrer Reichweite.
Shadow|Sombra|Sombra|Ombre|Schatten
Shadow range|Alcance de sombra|Alcance da sombra|Portée des ombres|Schattenreichweite
Range|Alcance|Alcance|Portée|Reichweite
The main light of the scene: direction, colour and strength.|La luz principal de la escena: dirección, color e intensidad.|A luz principal da cena: direção, cor e intensidade.|La lumière principale de la scène : direction, couleur et intensité.|Das Hauptlicht der Szene: Richtung, Farbe und Stärke.
A gradient sky with ambient light and optional fog.|Un cielo con degradado, luz ambiental y niebla opcional.|Um céu em degradê com luz ambiente e névoa opcional.|Un ciel dégradé avec lumière ambiante et brouillard optionnel.|Ein Farbverlauf-Himmel mit Umgebungslicht und optionalem Nebel.
An on-screen button for phones. It triggers an input action like a keyboard key.|Un botón en pantalla para móviles. Activa una acción de entrada como una tecla del teclado.|Um botão na tela para celulares. Dispara uma ação de entrada como uma tecla do teclado.|Un bouton à l'écran pour téléphones. Déclenche une action d'entrée comme une touche du clavier.|Eine Bildschirmtaste für Handys. Löst eine Eingabeaktion aus wie eine Tastaturtaste.
A virtual joystick for phones. It drives four input actions (left/right/up/down).|Un joystick virtual para móviles. Maneja cuatro acciones de entrada (izquierda/derecha/arriba/abajo).|Um joystick virtual para celulares. Controla quatro ações de entrada (esquerda/direita/cima/baixo).|Un joystick virtuel pour téléphones. Pilote quatre actions d'entrée (gauche/droite/haut/bas).|Ein virtueller Joystick für Handys. Steuert vier Eingabeaktionen (links/rechts/oben/unten).
Search|Buscar|Pesquisar|Rechercher|Suchen
Search everywhere...|Buscar en todo...|Pesquisar em tudo...|Tout rechercher...|Überall suchen...
Command palette...|Paleta de comandos...|Paleta de comandos...|Palette de commandes...|Befehlspalette...
File, node, > command, @ node, : line, # text|Archivo, nodo, > comando, @ nodo, : línea, # texto|Arquivo, nó, > comando, @ nó, : linha, # texto|Fichier, nœud, > commande, @ nœud, : ligne, # texte|Datei, Knoten, > Befehl, @ Knoten, : Zeile, # Text
No results.|Sin resultados.|Sem resultados.|Aucun résultat.|Keine Ergebnisse.
Go to line %d|Ir a la línea %d|Ir para a linha %d|Aller à la ligne %d|Gehe zu Zeile %d
open|abierto|aberto|ouvert|offen
recent|reciente|recente|récent|zuletzt
Find in script|Buscar en el script|Buscar no script|Chercher dans le script|Im Skript suchen
Show 2D view|Ver vista 2D|Ver vista 2D|Afficher la vue 2D|2D-Ansicht zeigen
Show 3D view|Ver vista 3D|Ver vista 3D|Afficher la vue 3D|3D-Ansicht zeigen
Script editor|Editor de scripts|Editor de scripts|Éditeur de scripts|Skript-Editor
Export Windows|Exportar Windows|Exportar Windows|Exporter Windows|Windows exportieren
Export Linux|Exportar Linux|Exportar Linux|Exporter Linux|Linux exportieren
Export Android|Exportar Android|Exportar Android|Exporter Android|Android exportieren
Copied %d node(s)|Copiados %d nodo(s)|%d nó(s) copiado(s)|%d nœud(s) copié(s)|%d Knoten kopiert
Nothing to paste: copy nodes first (Ctrl+C)|Nada que pegar: copia nodos antes (Ctrl+C)|Nada para colar: copie nós antes (Ctrl+C)|Rien à coller : copiez d'abord des nœuds (Ctrl+C)|Nichts einzufügen: erst Knoten kopieren (Strg+C)
Unlock: it can be picked and moved again|Desbloquear: se podrá elegir y mover de nuevo|Desbloquear: poderá ser escolhido e movido de novo|Déverrouiller : il pourra être choisi et déplacé|Entsperren: er kann wieder gewählt und bewegt werden
Lock: it cannot be picked or moved in the viewport|Bloquear: no se podrá elegir ni mover en la vista|Bloquear: não poderá ser escolhido nem movido na vista|Verrouiller : impossible à choisir ou déplacer dans la vue|Sperren: nicht wählbar oder verschiebbar in der Ansicht
Snap %d px|Imán %d px|Ímã %d px|Magnétisme %d px|Raster %d px
Snap off (Ctrl = 8)|Imán apagado (Ctrl = 8)|Ímã desligado (Ctrl = 8)|Magnétisme off (Ctrl = 8)|Raster aus (Strg = 8)
Filter output...|Filtrar salida...|Filtrar saída...|Filtrer la sortie...|Ausgabe filtern...
All messages|Todos los mensajes|Todas as mensagens|Tous les messages|Alle Meldungen
Warnings+|Avisos+|Avisos+|Alertes+|Warnungen+
Errors only|Solo errores|Só erros|Erreurs seules|Nur Fehler
Copy the output|Copiar la salida|Copiar a saída|Copier la sortie|Ausgabe kopieren
Output copied|Salida copiada|Saída copiada|Sortie copiée|Ausgabe kopiert
No messages match the filter.|Ningún mensaje coincide con el filtro.|Nenhuma mensagem corresponde ao filtro.|Aucun message ne correspond au filtre.|Keine Meldung passt zum Filter.
Close %s before deleting it|Cierra %s antes de borrarlo|Feche %s antes de excluir|Fermez %s avant de le supprimer|Schließe %s vor dem Löschen
Close the scene before renaming it|Cierra la escena antes de renombrarla|Feche a cena antes de renomeá-la|Fermez la scène avant de la renommer|Schließe die Szene vor dem Umbenennen
Created folder %s|Carpeta %s creada|Pasta %s criada|Dossier %s créé|Ordner %s erstellt
Created script %s|Script %s creado|Script %s criado|Script %s créé|Skript %s erstellt
ERROR: cannot create %s|ERROR: no se puede crear %s|ERRO: não é possível criar %s|ERREUR : impossible de créer %s|FEHLER: %s kann nicht erstellt werden
ERROR: cannot delete %s|ERROR: no se puede borrar %s|ERRO: não é possível excluir %s|ERREUR : impossible de supprimer %s|FEHLER: %s kann nicht gelöscht werden
ERROR: cannot rename %s|ERROR: no se puede renombrar %s|ERRO: não é possível renomear %s|ERREUR : impossible de renommer %s|FEHLER: %s kann nicht umbenannt werden
Pasted %d node(s) under '%s'|Pegados %d nodo(s) bajo '%s'|%d nó(s) colado(s) em '%s'|%d nœud(s) collé(s) sous '%s'|%d Knoten unter '%s' eingefügt
Renamed %s to %s (scripts and scenes that mention the old path are not updated)|%s renombrado a %s (los scripts y escenas que mencionan la ruta antigua no se actualizan)|%s renomeado para %s (scripts e cenas que citam o caminho antigo não são atualizados)|%s renommé en %s (les scripts et scènes qui citent l'ancien chemin ne sont pas mis à jour)|%s in %s umbenannt (Skripte und Szenen mit dem alten Pfad werden nicht angepasst)
Renamed '%s' to '%s'|'%s' renombrado a '%s'|'%s' renomeado para '%s'|'%s' renommé en '%s'|'%s' in '%s' umbenannt
The open scene cannot be deleted|La escena abierta no se puede borrar|A cena aberta não pode ser excluída|La scène ouverte ne peut pas être supprimée|Die geöffnete Szene kann nicht gelöscht werden
Play the game from its main scene (F5)|Jugar el juego desde su escena principal (F5)|Jogar o jogo a partir da cena principal (F5)|Lancer le jeu depuis sa scène principale (F5)|Spiel von der Hauptszene starten (F5)
Play only the open scene (F6)|Jugar solo la escena abierta (F6)|Jogar só a cena aberta (F6)|Lancer seulement la scène ouverte (F6)|Nur die offene Szene spielen (F6)
Play the game from its main scene|Jugar el juego desde su escena principal|Jogar o jogo a partir da cena principal|Lancer le jeu depuis sa scène principale|Spiel von der Hauptszene starten
Play only the open scene|Jugar solo la escena abierta|Jogar só a cena aberta|Lancer seulement la scène ouverte|Nur die offene Szene spielen
Choose a scene to play|Elegir una escena para jugar|Escolher uma cena para jogar|Choisir une scène à lancer|Szene zum Spielen wählen
PLAY A SCENE|JUGAR UNA ESCENA|JOGAR UMA CENA|LANCER UNE SCÈNE|SZENE SPIELEN
main|principal|principal|principale|Haupt
This project has no scenes yet.|Este proyecto aún no tiene escenas.|Este projeto ainda não tem cenas.|Ce projet n'a pas encore de scènes.|Dieses Projekt hat noch keine Szenen.
Open this node's script|Abrir el script de este nodo|Abrir o script deste nó|Ouvrir le script de ce nœud|Skript dieses Knotens öffnen
Attach a new script to the selected node|Adjuntar un script nuevo al nodo seleccionado|Anexar um novo script ao nó selecionado|Attacher un nouveau script au nœud sélectionné|Neues Skript an den gewählten Knoten anhängen
Attach a new script|Adjuntar un script nuevo|Anexar um novo script|Attacher un nouveau script|Neues Skript anhängen
Save the translations (Ctrl+S)|Guardar las traducciones (Ctrl+S)|Salvar as traduções (Ctrl+S)|Enregistrer les traductions (Ctrl+S)|Übersetzungen speichern (Strg+S)
Save the script (Ctrl+S)|Guardar el script (Ctrl+S)|Salvar o script (Ctrl+S)|Enregistrer le script (Ctrl+S)|Skript speichern (Strg+S)
Save the scene (Ctrl+S)|Guardar la escena (Ctrl+S)|Salvar a cena (Ctrl+S)|Enregistrer la scène (Ctrl+S)|Szene speichern (Strg+S)
Frame the selection or the game window (F)|Encuadrar la selección o la ventana del juego (F)|Enquadrar a seleção ou a janela do jogo (F)|Cadrer la sélection ou la fenêtre du jeu (F)|Auswahl oder Spielfenster einpassen (F)
Code size %d%%|Tamaño del código %d%%|Tamanho do código %d%%|Taille du code %d%%|Codegröße %d%%
Cut|Cortar|Recortar|Couper|Ausschneiden
Copy|Copiar|Copiar|Copier|Kopieren
Paste|Pegar|Colar|Coller|Einfügen
Select all|Seleccionar todo|Selecionar tudo|Tout sélectionner|Alles auswählen
Find...|Buscar...|Procurar...|Rechercher...|Suchen...
Find and replace...|Buscar y reemplazar...|Procurar e substituir...|Rechercher et remplacer...|Suchen und ersetzen...
Go to line...|Ir a la línea...|Ir para a linha...|Aller à la ligne...|Gehe zu Zeile...
Comment / uncomment|Comentar / descomentar|Comentar / descomentar|Commenter / décommenter|Auskommentieren / einkommentieren
Duplicate line|Duplicar línea|Duplicar linha|Dupliquer la ligne|Zeile duplizieren
Indent|Aumentar sangría|Aumentar recuo|Augmenter le retrait|Einrücken
Unindent|Reducir sangría|Diminuir recuo|Réduire le retrait|Ausrücken
EDITING|EDICIÓN|EDIÇÃO|ÉDITION|BEARBEITEN
Click a number to type it|Un clic en un número para escribirlo|Um clique num número para digitá-lo|Un clic sur un nombre pour le saisir|Klick auf eine Zahl zum Eintippen
Double-click a number to type it|Doble clic en un número para escribirlo|Duplo clique num número para digitá-lo|Double-clic sur un nombre pour le saisir|Doppelklick auf eine Zahl zum Eintippen
Search projects...|Buscar proyectos...|Procurar projetos...|Rechercher des projets...|Projekte suchen...
New project|Proyecto nuevo|Novo projeto|Nouveau projet|Neues Projekt
Start an empty project in a folder you choose|Empieza un proyecto vacío en la carpeta que elijas|Começa um projeto vazio numa pasta à tua escolha|Démarre un projet vide dans le dossier de votre choix|Beginnt ein leeres Projekt in einem Ordner Ihrer Wahl
Open a folder...|Abrir una carpeta...|Abrir uma pasta...|Ouvrir un dossier...|Ordner öffnen...
Pick a folder that already has a project.nuvia|Elige una carpeta que ya tenga un project.nuvia|Escolhe uma pasta que já tenha um project.nuvia|Choisissez un dossier contenant déjà un project.nuvia|Wählen Sie einen Ordner mit project.nuvia
Choose a project folder|Elige la carpeta del proyecto|Escolhe a pasta do projeto|Choisissez le dossier du projet|Projektordner wählen
Where should the project folder go?|¿Dónde va la carpeta del proyecto?|Onde fica a pasta do projeto?|Où placer le dossier du projet ?|Wohin soll der Projektordner?
No projects yet. Create one, or open a folder that has a project.nuvia.|Aún no hay proyectos. Crea uno, o abre una carpeta que tenga un project.nuvia.|Ainda não há projetos. Cria um, ou abre uma pasta com um project.nuvia.|Pas encore de projets. Créez-en un, ou ouvrez un dossier avec un project.nuvia.|Noch keine Projekte. Erstellen Sie eines oder öffnen Sie einen Ordner mit project.nuvia.
No project selected|Ningún proyecto seleccionado|Nenhum projeto selecionado|Aucun projet sélectionné|Kein Projekt ausgewählt
Click a project in the list.|Haz clic en un proyecto de la lista.|Clica num projeto da lista.|Cliquez sur un projet de la liste.|Klicken Sie ein Projekt in der Liste an.
Open it in the editor (or double-click it)|Ábrelo en el editor (o con doble clic)|Abre-o no editor (ou com duplo clique)|Ouvrez-le dans l'éditeur (ou double-clic)|Im Editor öffnen (oder Doppelklick)
Keep it at the top of the list|Lo mantiene arriba en la lista|Mantém-no no topo da lista|Le garde en haut de la liste|Hält es oben in der Liste
Stop keeping it at the top|Deja de mantenerlo arriba|Deixa de o manter no topo|Ne plus le garder en haut|Nicht mehr oben halten
Remove from the list|Quitar de la lista|Remover da lista|Retirer de la liste|Aus der Liste entfernen
Its files are not touched|No se tocan sus archivos|Os arquivos não são tocados|Ses fichiers ne sont pas touchés|Die Dateien bleiben unberührt
Delete from disk|Borrar del disco|Apagar do disco|Supprimer du disque|Von der Festplatte löschen
Erases the project folder|Borra la carpeta del proyecto|Apaga a pasta do projeto|Efface le dossier du projet|Löscht den Projektordner
Sure? Click again|¿Seguro? Haz clic otra vez|Certeza? Clica outra vez|Sûr ? Cliquez encore|Sicher? Noch einmal klicken
This erases the whole folder. It cannot be undone.|Esto borra toda la carpeta. No se puede deshacer.|Isto apaga a pasta toda. Não se pode desfazer.|Ceci efface tout le dossier. Irréversible.|Das löscht den ganzen Ordner. Nicht rückgängig zu machen.
Where to create it|Dónde crearlo|Onde criar|Où le créer|Wo erstellen
Create project|Crear proyecto|Criar projeto|Créer le projet|Projekt erstellen
Give it a name first|Primero ponle un nombre|Dá-lhe primeiro um nome|Donnez-lui d'abord un nom|Geben Sie zuerst einen Namen ein
Choose from a list...|Elegir de una lista...|Escolher de uma lista...|Choisir dans une liste...|Aus einer Liste wählen...
(none)|(ninguno)|(nenhum)|(aucun)|(keine)
(up one level)|(subir un nivel)|(subir um nível)|(monter d'un niveau)|(eine Ebene höher)
This computer|Este equipo|Este computador|Cet ordinateur|Dieser Computer
Nuvia project|Proyecto Nuvia|Projeto Nuvia|Projet Nuvia|Nuvia-Projekt
this node|este nodo|este nó|ce nœud|dieser Knoten
Choose|Elegir|Escolher|Choisir|Wählen
No matching files in this project.|No hay archivos que coincidan en este proyecto.|Nenhum arquivo correspondente neste projeto.|Aucun fichier correspondant dans ce projet.|Keine passenden Dateien in diesem Projekt.
Double-click a file, or select it and press Choose.|Doble clic en un archivo, o selecciónalo y pulsa Elegir.|Duplo clique num arquivo, ou seleciona-o e prime Escolher.|Double-cliquez un fichier, ou sélectionnez-le puis Choisir.|Doppelklick auf eine Datei, oder auswählen und Wählen drücken.
Double-click a node, or select it and press Choose.|Doble clic en un nodo, o selecciónalo y pulsa Elegir.|Duplo clique num nó, ou seleciona-o e prime Escolher.|Double-cliquez un nœud, ou sélectionnez-le puis Choisir.|Doppelklick auf einen Knoten, oder auswählen und Wählen drücken.
Open a folder, then press Choose to use it.|Entra en una carpeta y pulsa Elegir para usarla.|Entra numa pasta e prime Escolher para a usar.|Ouvrez un dossier puis Choisir pour l'utiliser.|Ordner öffnen, dann Wählen drücken.
Choose an image|Elige una imagen|Escolhe uma imagem|Choisissez une image|Bild wählen
Model|Modelo|Modelo|Modèle|Modell
Choose a 3D model|Elige un modelo 3D|Escolhe um modelo 3D|Choisissez un modèle 3D|3D-Modell wählen
Repeat|Repetir|Repetir|Répéter|Wiederholen
Glow|Brillo propio|Brilho próprio|Éclat propre|Leuchten
Bone|Hueso|Osso|Os|Knochen
Morphs|Deformaciones|Deformações|Déformations|Verformungen
Choose the bone it follows|Elige el hueso al que sigue|Escolhe o osso que segue|Choisissez l'os qu'il suit|Knochen wählen, dem er folgt
Double-click a name, or select it and press Choose.|Doble clic en un nombre, o selecciónalo y pulsa Elegir.|Duplo clique num nome, ou selecione-o e prima Escolher.|Double-cliquez sur un nom, ou sélectionnez-le et cliquez sur Choisir.|Doppelklick auf einen Namen, oder auswählen und Wählen drücken.
the model has no bone '%s'|el modelo no tiene ningún hueso '%s'|o modelo não tem nenhum osso '%s'|le modèle n'a pas d'os '%s'|das Modell hat keinen Knochen '%s'
Animation|Animación|Animação|Animation|Animation
Loop|En bucle|Em ciclo|En boucle|Schleife
Speed|Velocidad|Velocidade|Vitesse|Tempo
Select a Mesh3D first to assign %s|Selecciona primero un Mesh3D para asignar %s|Selecione um Mesh3D primeiro para atribuir %s|Sélectionnez d'abord un Mesh3D pour assigner %s|Wähle zuerst einen Mesh3D, um %s zuzuweisen
cannot read the model %s (see Output)|no se puede leer el modelo %s (mira Salida)|não é possível ler o modelo %s (veja Saída)|impossible de lire le modèle %s (voir Sortie)|Modell %s kann nicht gelesen werden (siehe Ausgabe)
Choose a tileset image|Elige la imagen del tileset|Escolhe a imagem do tileset|Choisissez l'image du tileset|Tileset-Bild wählen
Choose a font|Elige una fuente|Escolhe uma fonte|Choisissez une police|Schrift wählen
Choose a script|Elige un script|Escolhe um script|Choisissez un script|Skript wählen
Choose the body that moves|Elige el cuerpo que se mueve|Escolhe o corpo que se move|Choisissez le corps qui bouge|Beweglichen Körper wählen
Choose what it hangs from|Elige de qué cuelga|Escolhe de onde pende|Choisissez ce qui le retient|Aufhängung wählen
Choose the first scene of the game|Elige la primera escena del juego|Escolhe a primeira cena do jogo|Choisissez la première scène du jeu|Erste Szene des Spiels wählen
Choose the game icon|Elige el icono del juego|Escolhe o ícone do jogo|Choisissez l'icône du jeu|Spielsymbol wählen
(Pick with the button, type + Enter, or click an image in Files)|(Elige con el botón, escribe + Enter, o pulsa una imagen en Archivos)|(Escolhe com o botão, escreve + Enter, ou clica numa imagem em Arquivos)|(Choisissez avec le bouton, tapez + Entrée, ou cliquez une image dans Fichiers)|(Mit der Schaltfläche wählen, tippen + Enter, oder ein Bild in Dateien anklicken)
LANGUAGE FILES|ARCHIVOS DE IDIOMAS|ARQUIVOS DE IDIOMAS|FICHIERS DE LANGUES|SPRACHDATEIEN
New language file...|Archivo de idiomas nuevo...|Novo arquivo de idiomas...|Nouveau fichier de langues...|Neue Sprachdatei...
New language file|Archivo de idiomas nuevo|Novo arquivo de idiomas|Nouveau fichier de langues|Neue Sprachdatei
File name (.nlf is added)|Nombre del archivo (se añade .nlf)|Nome do arquivo (.nlf é adicionado)|Nom du fichier (.nlf est ajouté)|Dateiname (.nlf wird ergänzt)
No translation file yet.|Aún no hay archivo de traducción.|Ainda não há arquivo de tradução.|Pas encore de fichier de traduction.|Noch keine Übersetzungsdatei.
SCRIPTS|SCRIPTS|SCRIPTS|SCRIPTS|SKRIPTE
Filter scripts...|Filtrar scripts...|Filtrar scripts...|Filtrer les scripts...|Skripte filtern...
OUTLINE|ESQUEMA|ESTRUTURA|PLAN|GLIEDERUNG
Open a script to see its functions.|Abre un script para ver sus funciones.|Abre um script para ver as funções.|Ouvrez un script pour voir ses fonctions.|Öffnen Sie ein Skript, um seine Funktionen zu sehen.
Reset panel sizes|Restablecer tamaño de paneles|Repor tamanho dos painéis|Réinitialiser la taille des panneaux|Panelgrößen zurücksetzen
Drop: $path   (Ctrl: @ready var   Ctrl+Shift: @export var)|Soltar: $ruta   (Ctrl: @ready var   Ctrl+Mayús: @export var)|Soltar: $caminho   (Ctrl: @ready var   Ctrl+Shift: @export var)|Déposer : $chemin   (Ctrl : @ready var   Ctrl+Maj : @export var)|Ablegen: $Pfad   (Strg: @ready var   Strg+Umschalt: @export var)
Added @export var %s|Añadida @export var %s|Adicionada @export var %s|@export var %s ajoutée|@export var %s hinzugefügt
Added @ready var %s|Añadida @ready var %s|Adicionada @ready var %s|@ready var %s ajoutée|@ready var %s hinzugefügt
Script variables|Variables del script|Variáveis do script|Variables du script|Skript-Variablen
(default)|(por defecto)|(padrão)|(par défaut)|(Standard)
(default) - tick to override|(por defecto) - marca para cambiar|(padrão) - marca para alterar|(par défaut) - cochez pour changer|(Standard) - anhaken zum Ändern
Back to the script's default|Volver al valor del script|Voltar ao valor do script|Revenir à la valeur du script|Zurück zum Skript-Standard
CODE FONT|FUENTE DEL CÓDIGO|FONTE DO CÓDIGO|POLICE DU CODE|CODESCHRIFT
JetBrains Mono Regular|JetBrains Mono Regular|JetBrains Mono Regular|JetBrains Mono Regular|JetBrains Mono Regular
JetBrains Mono Medium (heavier)|JetBrains Mono Medium (más gruesa)|JetBrains Mono Medium (mais grossa)|JetBrains Mono Medium (plus épaisse)|JetBrains Mono Medium (kräftiger)
Detach|Quitar|Remover|Détacher|Lösen
Select the whole value when editing|Seleccionar todo el valor al editar|Selecionar todo o valor ao editar|Sélectionner toute la valeur à l'édition|Beim Bearbeiten den ganzen Wert markieren
2D gravity (px/s²)|Gravedad 2D (px/s²)|Gravidade 2D (px/s²)|Gravité 2D (px/s²)|2D-Schwerkraft (px/s²)
Include a small example (script and player)|Incluir un ejemplo pequeño (script y jugador)|Incluir um pequeno exemplo (script e jogador)|Inclure un petit exemple (script et joueur)|Kleines Beispiel einbeziehen (Skript und Spieler)
Fallback fonts (.ttf, comma separated)|Fuentes de respaldo (.ttf, separadas por comas)|Fontes de reserva (.ttf, separadas por vírgulas)|Polices de secours (.ttf, séparées par des virgules)|Ersatzschriften (.ttf, durch Kommas getrennt)
Check texts|Revisar textos|Verificar textos|Vérifier les textes|Texte prüfen
Export CSV|Exportar CSV|Exportar CSV|Exporter en CSV|CSV exportieren
Export CSV (;)|Exportar CSV (;)|Exportar CSV (;)|Exporter en CSV (;)|CSV exportieren (;)
Export JSON|Exportar JSON|Exportar JSON|Exporter en JSON|JSON exportieren
Import...|Importar...|Importar...|Importer...|Importieren...
Copy table|Copiar tabla|Copiar tabela|Copier le tableau|Tabelle kopieren
Paste cells|Pegar celdas|Colar células|Coller les cellules|Zellen einfügen
Undo|Deshacer|Desfazer|Annuler|Rückgängig
xx (pseudo)|xx (pseudo)|xx (pseudo)|xx (pseudo)|xx (Pseudo)
xx (pseudo) *|xx (pseudo) *|xx (pseudo) *|xx (pseudo) *|xx (Pseudo) *
Exported %s|Exportado %s|Exportado %s|Exporté %s|Exportiert %s
Exported texts to %s|Textos exportados a %s|Textos exportados para %s|Textes exportés vers %s|Texte nach %s exportiert
Table copied (paste it in Excel or Sheets)|Tabla copiada (pégala en Excel o Sheets)|Tabela copiada (cole no Excel ou Sheets)|Tableau copié (collez-le dans Excel ou Sheets)|Tabelle kopiert (in Excel oder Sheets einfügen)
Select a cell first|Selecciona antes una celda|Selecione antes uma célula|Sélectionnez d'abord une cellule|Wähle zuerst eine Zelle
Pasted %d cells|%d celdas pegadas|%d células coladas|%d cellules collées|%d Zellen eingefügt
Undone|Deshecho|Desfeito|Annulé|Rückgängig gemacht
%d texts found in scenes and scripts; the table has %d.|%d textos encontrados en escenas y scripts; la tabla tiene %d.|%d textos encontrados em cenas e scripts; a tabela tem %d.|%d textes trouvés dans les scènes et scripts ; le tableau en a %d.|%d Texte in Szenen und Skripten gefunden; die Tabelle hat %d.
WITHOUT A ROW IN THE TABLE (%d)|SIN FILA EN LA TABLA (%d)|SEM LINHA NA TABELA (%d)|SANS LIGNE DANS LE TABLEAU (%d)|OHNE ZEILE IN DER TABELLE (%d)
... and %d more|... y %d más|... e mais %d|... et %d de plus|... und %d weitere
Add %d texts to the table|Añadir %d textos a la tabla|Adicionar %d textos à tabela|Ajouter %d textes au tableau|%d Texte zur Tabelle hinzufügen
Added %d texts found in the project|Añadidos %d textos encontrados en el proyecto|Adicionados %d textos encontrados no projeto|%d textes trouvés dans le projet ajoutés|%d im Projekt gefundene Texte hinzugefügt
IN THE TABLE BUT NOT FOUND IN SCENES OR SCRIPTS (%d)|EN LA TABLA PERO NO ENCONTRADOS EN ESCENAS NI SCRIPTS (%d)|NA TABELA, MAS NÃO ENCONTRADOS EM CENAS OU SCRIPTS (%d)|DANS LE TABLEAU MAIS INTROUVABLES DANS LES SCÈNES ET SCRIPTS (%d)|IN DER TABELLE, ABER NICHT IN SZENEN ODER SKRIPTEN GEFUNDEN (%d)
A script that builds the key at run time (tr(name)) cannot be seen here: check before deleting.|Un script que arma la clave en ejecución (tr(nombre)) no se ve aquí: revisa antes de borrar.|Um script que monta a chave em execução (tr(nome)) não aparece aqui: confira antes de apagar.|Un script qui construit la clé à l'exécution (tr(nom)) n'apparaît pas ici : vérifiez avant de supprimer.|Ein Skript, das den Schlüssel zur Laufzeit bildet (tr(name)), ist hier nicht sichtbar: vor dem Löschen prüfen.
Click again to delete them|Pulsa otra vez para borrarlos|Clique de novo para apagá-los|Cliquez encore pour les supprimer|Nochmals klicken zum Löschen
Delete %d unused texts|Borrar %d textos sin usar|Apagar %d textos sem uso|Supprimer %d textes inutilisés|%d ungenutzte Texte löschen
Deleted %d unused texts|Borrados %d textos sin usar|Apagados %d textos sem uso|%d textes inutilisés supprimés|%d ungenutzte Texte gelöscht
EMPTY TEXTS BY LANGUAGE|TEXTOS VACÍOS POR IDIOMA|TEXTOS VAZIOS POR IDIOMA|TEXTES VIDES PAR LANGUE|LEERE TEXTE PRO SPRACHE
Every language is complete.|Todos los idiomas están completos.|Todos os idiomas estão completos.|Toutes les langues sont complètes.|Alle Sprachen sind vollständig.
Check again|Revisar de nuevo|Verificar de novo|Revérifier|Erneut prüfen
Close|Cerrar|Fechar|Fermer|Schließen
Import preview|Vista previa de la importación|Prévia da importação|Aperçu de l'importation|Importvorschau
Cannot import|No se puede importar|Não é possível importar|Importation impossible|Import nicht möglich
%d new texts, %d new translations, %d changed. Empty cells never overwrite anything.|%d textos nuevos, %d traducciones nuevas, %d cambiadas. Las celdas vacías nunca sobrescriben nada.|%d textos novos, %d traduções novas, %d alteradas. Células vazias nunca sobrescrevem nada.|%d nouveaux textes, %d nouvelles traductions, %d modifiées. Les cellules vides n'écrasent jamais rien.|%d neue Texte, %d neue Übersetzungen, %d geändert. Leere Zellen überschreiben nie etwas.
Apply|Aplicar|Aplicar|Appliquer|Anwenden
Imported %d changes from %s|Importados %d cambios desde %s|Importadas %d alterações de %s|%d modifications importées depuis %s|%d Änderungen aus %s importiert
the file is empty|el archivo está vacío|o arquivo está vazio|le fichier est vide|die Datei ist leer
cannot read the file|no se puede leer el archivo|não é possível ler o arquivo|impossible de lire le fichier|die Datei kann nicht gelesen werden
note|nota|nota|note|Notiz
General|General|Geral|Général|Allgemein
Display|Pantalla|Tela|Affichage|Anzeige
Physics|Física|Física|Physique|Physik
Input|Entrada|Entrada|Entrées|Eingabe
Languages|Idiomas|Idiomas|Langues|Sprachen
Globals|Globales|Globais|Globales|Globale
Export|Exportar|Exportar|Exporter|Exportieren
GAME|JUEGO|JOGO|JEU|SPIEL
PHYSICS|FÍSICA|FÍSICA|PHYSIQUE|PHYSIK
INPUT ACTIONS|ACCIONES DE ENTRADA|AÇÕES DE ENTRADA|ACTIONS D'ENTRÉE|EINGABEAKTIONEN
GLOBALS (AUTOLOAD)|GLOBALES (AUTOLOAD)|GLOBAIS (AUTOLOAD)|GLOBALES (AUTOLOAD)|GLOBALE (AUTOLOAD)
Each action lists the keys that trigger it (names like Space, Left, A, Left Shift). Use Input.is_action_pressed("name"). The ui_* actions come with defaults.|Cada acción lista las teclas que la activan (nombres como Space, Left, A, Left Shift). Usa Input.is_action_pressed("nombre"). Las acciones ui_* traen valores por defecto.|Cada ação lista as teclas que a ativam (nomes como Space, Left, A, Left Shift). Use Input.is_action_pressed("nome"). As ações ui_* vêm com valores padrão.|Chaque action liste les touches qui la déclenchent (noms comme Space, Left, A, Left Shift). Utilisez Input.is_action_pressed("nom"). Les actions ui_* ont des valeurs par défaut.|Jede Aktion listet die auslösenden Tasten (Namen wie Space, Left, A, Left Shift). Nutze Input.is_action_pressed("name"). Die ui_*-Aktionen haben Standardwerte.
Press a button...|Pulsa un botón...|Pressione um botão...|Appuyez sur un bouton...|Taste oder Knopf...
Add keyboard key|Añadir tecla|Adicionar tecla|Ajouter une touche|Taste hinzufügen
New action|Nueva acción|Nova ação|Nouvelle action|Neue Aktion
Scripts or scenes created when the game starts, in this order. They stay alive when the scene changes and any script can use them by name, e.g. Score.points. Pick names of your own.|Scripts o escenas que se crean al iniciar el juego, en este orden. Siguen vivos al cambiar de escena y cualquier script puede usarlos por su nombre, p. ej. Score.points. Elige tus propios nombres.|Scripts ou cenas criados ao iniciar o jogo, nesta ordem. Continuam vivos ao trocar de cena e qualquer script pode usá-los pelo nome, ex.: Score.points. Escolha seus próprios nomes.|Scripts ou scènes créés au démarrage du jeu, dans cet ordre. Ils restent actifs au changement de scène et tout script peut les utiliser par leur nom, ex. Score.points. Choisissez vos propres noms.|Skripte oder Szenen, die beim Spielstart in dieser Reihenfolge erzeugt werden. Sie bleiben beim Szenenwechsel bestehen und jedes Skript kann sie mit Namen nutzen, z. B. Score.points. Wähle eigene Namen.
Script or scene|Script o escena|Script ou cena|Script ou scène|Skript oder Szene
Choose a script or scene|Elige un script o una escena|Escolha um script ou cena|Choisissez un script ou une scène|Skript oder Szene wählen
Move up|Subir|Subir|Monter|Nach oben
Remove|Quitar|Remover|Retirer|Entfernen
Add global|Añadir global|Adicionar global|Ajouter une globale|Globale hinzufügen
Input action %d needs a name without spaces|La acción de entrada %d necesita un nombre sin espacios|A ação de entrada %d precisa de um nome sem espaços|L'action d'entrée %d a besoin d'un nom sans espaces|Eingabeaktion %d braucht einen Namen ohne Leerzeichen
Input action '%s' appears twice|La acción de entrada '%s' está repetida|A ação de entrada '%s' está repetida|L'action d'entrée '%s' apparaît deux fois|Eingabeaktion '%s' kommt doppelt vor
'%s' is not a key name (action %s)|'%s' no es el nombre de una tecla (acción %s)|'%s' não é o nome de uma tecla (ação %s)|'%s' n'est pas un nom de touche (action %s)|'%s' ist kein Tastenname (Aktion %s)
Global %d needs a name made of letters, digits and _|La global %d necesita un nombre de letras, dígitos y _|A global %d precisa de um nome com letras, dígitos e _|La globale %d a besoin d'un nom de lettres, chiffres et _|Globale %d braucht einen Namen aus Buchstaben, Ziffern und _
'%s' is already used by the engine|'%s' ya lo usa el motor|'%s' já é usado pelo motor|'%s' est déjà utilisé par le moteur|'%s' wird bereits vom Motor verwendet
Global '%s' appears twice|La global '%s' está repetida|A global '%s' está repetida|La globale '%s' apparaît deux fois|Globale '%s' kommt doppelt vor
Global '%s' needs a script or scene|La global '%s' necesita un script o una escena|A global '%s' precisa de um script ou cena|La globale '%s' a besoin d'un script ou d'une scène|Globale '%s' braucht ein Skript oder eine Szene
Konsole|Konsole|Konsole|Konsole|Konsole
KONSOLE (DEVELOPER CONSOLE)|KONSOLE (CONSOLA DE DESARROLLO)|KONSOLE (CONSOLA DE DESENVOLVIMENTO)|KONSOLE (CONSOLE DE DÉVELOPPEMENT)|KONSOLE (ENTWICKLERKONSOLE)
In development runs (Play, nuvia run) and debug exports the Konsole opens with the ` key (or F12). In a normal export it is OFF and cannot be turned on. Choose On only if you want your players to have a console that runs the commands your game registers (Konsole.register).|En ejecuciones de desarrollo (Jugar, nuvia run) y exportaciones debug la Konsole se abre con la tecla ` (o F12). En una exportación normal está APAGADA y no se puede encender. Elige Activada solo si quieres que tus jugadores tengan una consola que ejecute los comandos que registra tu juego (Konsole.register).|Em execuções de desenvolvimento (Jogar, nuvia run) e exportações debug a Konsole abre com a tecla ` (ou F12). Numa exportação normal fica DESLIGADA e não pode ser ligada. Escolha Ligada só se quiser que seus jogadores tenham um console que execute os comandos que seu jogo registra (Konsole.register).|En exécution de développement (Jouer, nuvia run) et exports debug, la Konsole s'ouvre avec la touche ` (ou F12). Dans un export normal elle est DÉSACTIVÉE et ne peut pas être activée. Choisissez Activée seulement si vous voulez que vos joueurs aient une console exécutant les commandes enregistrées par votre jeu (Konsole.register).|In Entwicklungsläufen (Spielen, nuvia run) und Debug-Exporten öffnet sich die Konsole mit der Taste ` (oder F12). In einem normalen Export ist sie AUS und nicht aktivierbar. Wähle An nur, wenn deine Spieler eine Konsole für die vom Spiel registrierten Befehle (Konsole.register) bekommen sollen.
Konsole in release|Konsole en release|Konsole em release|Konsole en release|Konsole im Release
Open with (release)|Abrir con (release)|Abrir com (release)|Ouvrir avec (release)|Öffnen mit (Release)
New password|Contraseña nueva|Nova senha|Nouveau mot de passe|Neues Passwort
A password is set. Type a new one to change it. Only a hash is saved.|Hay una contraseña. Escribe otra para cambiarla. Solo se guarda un hash.|Há uma senha. Digite outra para mudá-la. Só um hash é salvo.|Un mot de passe est défini. Tapez-en un autre pour le changer. Seul un hash est enregistré.|Ein Passwort ist gesetzt. Gib ein neues ein, um es zu ändern. Nur ein Hash wird gespeichert.
No password: anyone who knows the key combination can open it. Default combination: ctrl+shift+f10.|Sin contraseña: cualquiera que conozca la combinación puede abrirla. Combinación por defecto: ctrl+shift+f10.|Sem senha: qualquer um que conheça a combinação pode abri-la. Combinação padrão: ctrl+shift+f10.|Sans mot de passe : quiconque connaît la combinaison peut l'ouvrir. Combinaison par défaut : ctrl+shift+f10.|Ohne Passwort: wer die Tastenkombination kennt, kann sie öffnen. Standard: ctrl+shift+f10.
Remove password|Quitar contraseña|Remover senha|Retirer le mot de passe|Passwort entfernen
Live|En vivo|Ao vivo|En direct|Live
Play the game (F5) to see its node tree here and edit positions while it runs. Changes affect the running game only.|Juega (F5) para ver aquí el árbol de nodos del juego y editar posiciones mientras corre. Los cambios afectan solo al juego en marcha.|Jogue (F5) para ver aqui a árvore de nós do jogo e editar posições enquanto roda. As alterações afetam só o jogo em execução.|Lancez le jeu (F5) pour voir ici son arbre de nœuds et modifier les positions pendant l'exécution. Les changements n'affectent que le jeu en cours.|Starte das Spiel (F5), um hier den Knotenbaum zu sehen und Positionen zur Laufzeit zu ändern. Änderungen betreffen nur das laufende Spiel.
Waiting for the game...|Esperando al juego...|Aguardando o jogo...|En attente du jeu...|Warte auf das Spiel...
Position|Posición|Posição|Position|Position
Reload scripts|Recargar scripts|Recarregar scripts|Recharger les scripts|Skripte neu laden
Pick a node to edit its position.|Elige un nodo para editar su posición.|Escolha um nó para editar sua posição.|Choisissez un nœud pour modifier sa position.|Wähle einen Knoten, um seine Position zu ändern.
Export XLSX|Exportar XLSX|Exportar XLSX|Exporter en XLSX|XLSX exportieren
Export PO|Exportar PO|Exportar PO|Exporter en PO|PO exportieren
Exported %d .po files + .pot to export/|Exportados %d archivos .po + .pot en export/|Exportados %d arquivos .po + .pot em export/|%d fichiers .po + .pot exportés dans export/|%d .po-Dateien + .pot nach export/ exportiert
Exported %d .po files to export/|Exportados %d archivos .po en export/|Exportados %d arquivos .po em export/|%d fichiers .po exportés dans export/|%d .po-Dateien nach export/ exportiert
Choose a .csv, .json, .xlsx or .po to import|Elige un .csv, .json, .xlsx o .po para importar|Escolha um .csv, .json, .xlsx ou .po para importar|Choisissez un .csv, .json, .xlsx ou .po à importer|Wähle eine .csv, .json, .xlsx oder .po zum Importieren
WIDER THAN THEIR BOX, OR 140%% OF THE ORIGINAL (%d): may not fit|MÁS ANCHOS QUE SU CAJA, O 140%% DEL ORIGINAL (%d): puede no caber|MAIS LARGOS QUE A CAIXA, OU 140%% DO ORIGINAL (%d): pode não caber|PLUS LARGES QUE LEUR BOÎTE, OU 140%% DE L'ORIGINAL (%d) : peut ne pas rentrer|BREITER ALS IHR KASTEN ODER 140%% DES ORIGINALS (%d): passt evtl. nicht
Y AXIS|EJE Y|EIXO Y|AXE Y|Y-ACHSE
Y axis|Eje Y|Eixo Y|Axe Y|Y-Achse
Down: y grows towards the bottom of the screen (like most 2D engines). Up: y grows upwards, the origin is the bottom-left corner and positive rotation is counterclockwise. Changing it moves every node: choose it when the project starts.|Abajo: y crece hacia el borde inferior de la pantalla (como en la mayoría de motores 2D). Arriba: y crece hacia arriba, el origen es la esquina inferior izquierda y la rotación positiva es antihoraria. Cambiarlo mueve todos los nodos: elígelo al empezar el proyecto.|Baixo: y cresce para a borda inferior da tela (como na maioria dos motores 2D). Cima: y cresce para cima, a origem é o canto inferior esquerdo e a rotação positiva é anti-horária. Mudar isso move todos os nós: escolha ao começar o projeto.|Bas : y croît vers le bas de l'écran (comme la plupart des moteurs 2D). Haut : y croît vers le haut, l'origine est le coin inférieur gauche et la rotation positive est antihoraire. Le changer déplace tous les nœuds : choisissez-le au début du projet.|Unten: y wächst zum unteren Bildschirmrand (wie in den meisten 2D-Engines). Oben: y wächst nach oben, der Ursprung ist die untere linke Ecke und positive Drehung ist gegen den Uhrzeigersinn. Eine Änderung verschiebt alle Knoten: am Projektanfang wählen.
down|abajo|baixo|bas|unten
up|arriba|cima|haut|oben
%d nodes selected: edits apply to all|%d nodos seleccionados: los cambios se aplican a todos|%d nós selecionados: as alterações aplicam-se a todos|%d nœuds sélectionnés : les modifications s'appliquent à tous|%d Knoten ausgewählt: Änderungen gelten für alle
Search in files...|Buscar en archivos...|Pesquisar nos ficheiros...|Rechercher dans les fichiers...|In Dateien suchen...
Used in|Usado en|Usado em|Utilisé dans|Verwendet in
not found in any script or scene|no aparece en ningún script ni escena|não aparece em nenhum script nem cena|introuvable dans les scripts et scènes|in keinem Skript oder keiner Szene gefunden
Only not reviewed|Solo sin revisar|Só por rever|Seulement non relus|Nur ungeprüfte
Reviewed (click to undo)|Revisado (clic: deshacer)|Revisto (clique: desfazer)|Relu (clic : annuler)|Geprüft (Klick: zurück)
Mark as reviewed|Marcar como revisado|Marcar como revisto|Marquer comme relu|Als geprüft markieren
Debug|Depurar|Depurar|Débogage|Debuggen
Continue|Continuar|Continuar|Continuer|Fortsetzen
Step over|Paso a paso|Passar por cima|Pas à pas principal|Überspringen
Step into|Entrar|Entrar|Pas à pas détaillé|Einzelschritt
Step out|Salir|Sair|Pas à pas sortant|Hinausspringen
Call stack|Pila de llamadas|Pilha de chamadas|Pile d'appels|Aufrufliste
Locals|Variables locales|Variáveis locais|Variables locales|Lokale Variablen
Script variables|Variables del script|Variáveis do script|Variables du script|Skriptvariablen
(none)|(ninguna)|(nenhuma)|(aucune)|(keine)
%d breakpoints|%d puntos de ruptura|%d pontos de interrupção|%d points d'arrêt|%d Haltepunkte
Paused at %s:%d   (F8 continue, F10 over, F11 into, Shift+F11 out)|Pausado en %s:%d   (F8 continuar, F10 paso, F11 entrar, Mayús+F11 salir)|Em pausa em %s:%d   (F8 continuar, F10 passar, F11 entrar, Shift+F11 sair)|En pause à %s:%d   (F8 continuer, F10 pas, F11 entrer, Maj+F11 sortir)|Angehalten bei %s:%d   (F8 weiter, F10 überspringen, F11 hinein, Umschalt+F11 hinaus)
Running... (it stops at the breakpoints you set)|Ejecutando... (se detiene en los puntos de ruptura que pongas)|A executar... (para nos pontos de interrupção que definir)|En cours... (s'arrête aux points d'arrêt que vous placez)|Läuft... (hält an den gesetzten Haltepunkten an)
Click the gutter of a script (or press F9) to set a breakpoint, then press Play.|Haz clic en el margen de un script (o pulsa F9) para poner un punto de ruptura y luego pulsa Jugar.|Clique na margem de um script (ou prima F9) para definir um ponto de interrupção e depois prima Jogar.|Cliquez dans la marge d'un script (ou F9) pour placer un point d'arrêt, puis lancez le jeu.|Klicke in den Rand eines Skripts (oder F9) für einen Haltepunkt und starte dann das Spiel.
Breakpoint at %s:%d|Punto de ruptura en %s:%d|Ponto de interrupção em %s:%d|Point d'arrêt à %s:%d|Haltepunkt bei %s:%d
Breakpoint removed at %s:%d|Punto de ruptura quitado en %s:%d|Ponto de interrupção removido em %s:%d|Point d'arrêt retiré à %s:%d|Haltepunkt entfernt bei %s:%d
Language font %d needs a language code (es, ja, zh-TW...)|La fuente de idioma %d necesita un código de idioma (es, ja, zh-TW...)|A fonte de idioma %d precisa de um código de idioma (es, ja, zh-TW...)|La police de langue %d a besoin d'un code de langue (es, ja, zh-TW...)|Die Schrift Nr. %d braucht einen Sprachcode (es, ja, zh-TW...)
Language '%s' appears twice in the fonts|El idioma '%s' aparece dos veces en las fuentes|O idioma '%s' aparece duas vezes nas fontes|La langue '%s' apparaît deux fois dans les polices|Die Sprache '%s' kommt bei den Schriften doppelt vor
FONTS PER LANGUAGE|FUENTES POR IDIOMA|FONTES POR IDIOMA|POLICES PAR LANGUE|SCHRIFTEN PRO SPRACHE
Han characters look different in Japanese and Chinese, so each language can have its own fonts. 'Font' is used by the Labels that do not choose one; 'Fallback fonts' are tried first in that language, then the general list above.|Los caracteres Han se ven distintos en japonés y chino, así que cada idioma puede tener sus fuentes. 'Fuente' la usan los Label que no eligen una; las 'Fuentes de respaldo' se prueban primero en ese idioma, luego la lista general de arriba.|Os caracteres Han parecem diferentes em japonês e chinês, por isso cada idioma pode ter as suas fontes. A 'Fonte' é usada pelos Label que não escolhem uma; as 'Fontes de reserva' são tentadas primeiro nesse idioma, depois a lista geral acima.|Les caractères Han diffèrent en japonais et en chinois : chaque langue peut avoir ses polices. 'Police' sert aux Label qui n'en choisissent pas ; les 'Polices de secours' sont essayées d'abord dans cette langue, puis la liste générale ci-dessus.|Han-Zeichen sehen auf Japanisch und Chinesisch verschieden aus, deshalb kann jede Sprache eigene Schriften haben. 'Schrift' nutzen Labels ohne eigene Wahl; die 'Ersatzschriften' werden in dieser Sprache zuerst probiert, danach die allgemeine Liste oben.
Language code|Código de idioma|Código do idioma|Code de langue|Sprachcode
Font|Fuente|Fonte|Police|Schrift
Choose a font|Elige una fuente|Escolha uma fonte|Choisissez une police|Schrift wählen
Fallback fonts|Fuentes de respaldo|Fontes de reserva|Polices de secours|Ersatzschriften
Add language font|Añadir fuente de idioma|Adicionar fonte de idioma|Ajouter une police de langue|Sprachschrift hinzufügen
%d points. Drag them in the view; Ctrl+click an edge to add one, or a point to remove it.|%d puntos. Arrástralos en la vista; Ctrl+clic en un borde añade uno, y en un punto lo quita.|%d pontos. Arraste-os na vista; Ctrl+clique numa aresta adiciona um, e num ponto o remove.|%d points. Faites-les glisser dans la vue ; Ctrl+clic sur un bord en ajoute un, sur un point le retire.|%d Punkte. In der Ansicht ziehen; Strg+Klick auf eine Kante fügt einen hinzu, auf einen Punkt entfernt ihn.
A polygon needs at least 3 points|Un polígono necesita al menos 3 puntos|Um polígono precisa de pelo menos 3 pontos|Un polygone a besoin d'au moins 3 points|Ein Polygon braucht mindestens 3 Punkte
Break force|Fuerza de rotura|Força de ruptura|Force de rupture|Bruchkraft
COLLISION LAYER NAMES|NOMBRES DE LAS CAPAS DE COLISIÓN|NOMES DAS CAMADAS DE COLISÃO|NOMS DES COUCHES DE COLLISION|NAMEN DER KOLLISIONSEBENEN
Scripts can use the name instead of the number: body.layer = "enemies". A layer without a name keeps working by its number.|Los scripts pueden usar el nombre en vez del número: body.layer = "enemies". Una capa sin nombre sigue funcionando por su número.|Os scripts podem usar o nome em vez do número: body.layer = "enemies". Uma camada sem nome continua funcionando pelo número.|Les scripts peuvent utiliser le nom au lieu du numéro : body.layer = "enemies". Une couche sans nom fonctionne toujours par son numéro.|Skripte können den Namen statt der Nummer nutzen: body.layer = "enemies". Eine Ebene ohne Namen funktioniert weiter über ihre Nummer.
Layer name '%s' appears twice|El nombre de capa '%s' aparece dos veces|O nome de camada '%s' aparece duas vezes|Le nom de couche '%s' apparaît deux fois|Der Ebenenname '%s' kommt zweimal vor
A flat box, circle or polygon with a colour. Can be solid for physics: floors, slopes, crates, balls.|Una caja, círculo o polígono plano con color. Puede ser sólido para la física: suelos, rampas, cajas, pelotas.|Uma caixa, círculo ou polígono plano com cor. Pode ser sólido para a física: chãos, rampas, caixas, bolas.|Une boîte, un cercle ou un polygone plat avec une couleur. Peut être solide pour la physique : sols, pentes, caisses, balles.|Ein flacher Kasten, Kreis oder ein Polygon mit Farbe. Kann für die Physik fest sein: Böden, Rampen, Kisten, Bälle.
A 2D character controller: set its velocity and it walks, jumps, climbs slopes and stops at walls.|Un controlador de personaje 2D: dale velocidad y camina, salta, sube rampas y se detiene en las paredes.|Um controlador de personagem 2D: defina a velocidade e ele anda, pula, sobe rampas e para nas paredes.|Un contrôleur de personnage 2D : donnez-lui une vitesse et il marche, saute, monte les pentes et s'arrête aux murs.|Eine 2D-Figurensteuerung: Geschwindigkeit setzen, und sie läuft, springt, steigt Rampen hinauf und hält an Wänden.
A 3D zone that detects bodies entering or leaving (signals body_entered / body_exited).|Una zona 3D que detecta cuerpos que entran o salen (señales body_entered / body_exited).|Uma zona 3D que detecta corpos entrando ou saindo (sinais body_entered / body_exited).|Une zone 3D qui détecte les corps qui entrent ou sortent (signaux body_entered / body_exited).|Ein 3D-Bereich, der erkennt, wenn Körper ein- oder austreten (Signale body_entered / body_exited).
'''
import os, sys
LANGS = ["es", "pt", "fr", "de"]
EXTRA_LANGS = ["ru", "ja", "zh", "zh-TW", "ko"]  # one tools/gen_editor_lang_<code>.txt each: lines "English key|translation"
EXTRA = {}
for _c in EXTRA_LANGS:
    EXTRA[_c] = {}
    _p = os.path.join(os.path.dirname(os.path.abspath(__file__)), "gen_editor_lang_%s.txt" % _c)
    if os.path.exists(_p):
        for _l in open(_p, encoding="utf-8").read().splitlines():
            if _l.strip():
                _k, _v = _l.split("|", 1)
                EXTRA[_c][_k] = _v
NAMES = {"en": "English", "es": "Español", "pt": "Português", "fr": "Français", "de": "Deutsch", "ru": "Русский", "ja": "日本語", "zh": "简体中文", "zh-TW": "繁體中文", "ko": "한국어"}

sys.path.insert(0, os.path.dirname(__file__))
try:
    from gen_editor_lang_extra import EXTRA as EXTRA_ES  # diagnostics / hover cards (es only, see the file)
except ImportError:
    EXTRA_ES = ""

rows = []
for line in (T + EXTRA_ES).strip().splitlines():
    if not line.strip(): continue
    parts = line.split("|")
    assert len(parts) in (2, 5), line
    rows.append(parts)

out = ["# Editor translations (English text = key). Generated by tools/gen_editor_lang.py - edit that table, or this file by hand.",
       "# Same format as the games' own .nlf files: see docs/I18N.md.",
       "nlf = 1", "languages = en, es, pt, fr, de, ru, ja, zh, zh-TW, ko"]
for c, n in NAMES.items(): out.append("name.%s = %s" % (c, n))
seen = set()
for r in rows:
    key = r[0]
    if key in seen: continue
    seen.add(key)
    out.append("")
    out.append("[%s]" % key)
    cols = LANGS if len(r) == 5 else ["es"]
    for c, v in zip(cols, r[1:]):
        out.append("%s = %s" % (c, v.replace("\\", "\\\\").replace("\n", "\\n")))
    for _c in EXTRA_LANGS:
        if key in EXTRA[_c]: out.append("%s = %s" % (_c, EXTRA[_c][key].replace("\\", "\\\\").replace("\n", "\\n")))
os.makedirs("src/editor/lang", exist_ok=True)
open("src/editor/lang/editor.nlf", "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")
print(len(seen), "entries")
