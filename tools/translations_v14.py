"""Strings added in 1.4: folder contents, look-alike names, what a search left out. [el, it, de, uk]"""

T = {
    "Not searched, could not be read (check permissions): %@": [
        "Δεν ελέγχθηκαν, δεν ήταν δυνατή η ανάγνωση (δες τα δικαιώματα): %@",
        "Non esaminati, lettura impossibile (controlla i permessi): %@",
        "Nicht durchsucht, nicht lesbar (Zugriffsrechte prüfen): %@",
        "Не переглянуто, не вдалося прочитати (перевірте права доступу): %@"],
    "Not searched, the path is too long for macOS: %@": [
        "Δεν ελέγχθηκαν, η διαδρομή είναι πολύ μεγάλη για το macOS: %@",
        "Non esaminati, il percorso è troppo lungo per macOS: %@",
        "Nicht durchsucht, der Pfad ist zu lang für macOS: %@",
        "Не переглянуто, шлях задовгий для macOS: %@"],
    "Not searched inside, links to other folders: %@": [
        "Δεν ελέγχθηκε το εσωτερικό, σύνδεσμοι προς άλλους φακέλους: %@",
        "Contenuto non esaminato, link ad altre cartelle: %@",
        "Inhalt nicht durchsucht, Links zu anderen Ordnern: %@",
        "Вміст не переглянуто, посилання на інші папки: %@"],
    "Not searched inside, packages: %@": [
        "Δεν ελέγχθηκε το εσωτερικό, πακέτα: %@",
        "Contenuto non esaminato, pacchetti: %@",
        "Inhalt nicht durchsucht, Pakete: %@",
        "Вміст не переглянуто, пакети: %@"],
    "Its folder path is too long for macOS. Shorten the folders above it first": [
        "Η διαδρομή του είναι πολύ μεγάλη για το macOS. Συντόμευσε πρώτα τους φακέλους που το περιέχουν",
        "Il percorso è troppo lungo per macOS. Accorcia prima le cartelle che lo contengono",
        "Der Pfad ist zu lang für macOS. Kürze zuerst die übergeordneten Ordner",
        "Шлях задовгий для macOS. Спершу скоротіть назви папок вище"],
    "Spotlight lists only what it has indexed. Turn it off for a complete search.": [
        "Το Spotlight δείχνει μόνο ό,τι έχει ευρετηριάσει. Απενεργοποίησέ το για πλήρη αναζήτηση.",
        "Spotlight elenca solo ciò che ha indicizzato. Disattivalo per una ricerca completa.",
        "Spotlight zeigt nur, was indiziert ist. Für eine vollständige Suche ausschalten.",
        "Spotlight показує лише проіндексоване. Вимкніть його для повного пошуку."],
    "Type a name to search for first. Every checked item must contain it.": [
        "Γράψε πρώτα ένα όνομα για αναζήτηση. Κάθε επιλεγμένο στοιχείο πρέπει να το περιέχει.",
        "Digita prima un nome da cercare. Ogni elemento selezionato deve contenerlo.",
        "Gib zuerst einen Suchbegriff ein. Jedes markierte Objekt muss ihn enthalten.",
        "Спершу введіть назву для пошуку. Її має містити кожен позначений елемент."],
    "Adding…": ["Προσθήκη…", "Aggiunta in corso…", "Wird hinzugefügt …", "Додавання…"],
    "Adding stopped. Nothing was added.": [
        "Η προσθήκη διακόπηκε. Δεν προστέθηκε τίποτα.", "Aggiunta interrotta. Non è stato aggiunto nulla.",
        "Hinzufügen gestoppt. Es wurde nichts hinzugefügt.", "Додавання зупинено. Нічого не додано."],
    "Could not add: %@": ["Αποτυχία προσθήκης: %@", "Impossibile aggiungere: %@",
                          "Hinzufügen nicht möglich: %@", "Не вдалося додати: %@"],
    "with folder contents": ["με τα περιεχόμενα φακέλων", "con il contenuto delle cartelle",
                             "mit Ordnerinhalt", "із вмістом папок"],
    "A folder you add or drag onto the list brings everything inside it, as Files, Folders, Hidden and Filters allow. Off adds only the folder itself.": [
        "Ένας φάκελος που προσθέτεις ή σέρνεις στη λίστα φέρνει και όλα τα περιεχόμενά του, όσα επιτρέπουν τα Αρχεία, Φάκελοι, Κρυφά και Φίλτρα. Αν είναι ανενεργό, προστίθεται μόνο ο ίδιος ο φάκελος.",
        "Una cartella aggiunta o trascinata nell’elenco porta con sé tutto il contenuto, secondo File, Cartelle, Nascosti e Filtri. Se disattivato, si aggiunge solo la cartella.",
        "Ein hinzugefügter oder auf die Liste gezogener Ordner bringt seinen gesamten Inhalt mit, soweit Dateien, Ordner, Versteckte und Filter es zulassen. Aus: nur der Ordner selbst.",
        "Папка, яку додано чи перетягнуто до списку, додає весь свій вміст відповідно до параметрів файлів, папок, прихованих і фільтрів. Вимкнено: лише сама папка."],
    "Exact accents": ["Ακριβείς τόνοι", "Accenti esatti", "Akzente genau", "Точні наголоси"],
    "Off: plain letters also find accented ones and a space finds every kind of space, so αρχειο finds Αρχείο. On: only exactly the characters typed.": [
        "Ανενεργό: τα άτονα γράμματα βρίσκουν και τα τονισμένα, και το κενό κάθε είδος κενού, οπότε το αρχειο βρίσκει το Αρχείο. Ενεργό: μόνο οι χαρακτήρες ακριβώς όπως πληκτρολογήθηκαν.",
        "Disattivato: le lettere semplici trovano anche quelle accentate e lo spazio ogni tipo di spazio, quindi αρχειο trova Αρχείο. Attivato: solo i caratteri esatti digitati.",
        "Aus: Einfache Buchstaben finden auch solche mit Akzent, ein Leerzeichen jede Art von Leerzeichen; αρχειο findet also Αρχείο. Ein: nur genau die eingegebenen Zeichen.",
        "Вимкнено: звичайні літери знаходять і літери з діакритикою, а пробіл — будь-який вид пробілу, тож αρχειο знаходить Αρχείο. Увімкнено: лише точно введені символи."],
    "unchanged: found only in the extension": [
        "χωρίς αλλαγή: βρέθηκε μόνο στην κατάληξη", "invariato: trovato solo nell’estensione",
        "unverändert: nur in der Endung gefunden", "без змін: знайдено лише в розширенні"],
    "Turn off Keep extension to change it.": [
        "Απενεργοποίησε τη διατήρηση κατάληξης για να αλλάξει.", "Disattiva il mantenimento dell’estensione per modificarlo.",
        "Zum Ändern das Beibehalten der Endung ausschalten.", "Вимкніть збереження розширення, щоб змінити його."],
}
