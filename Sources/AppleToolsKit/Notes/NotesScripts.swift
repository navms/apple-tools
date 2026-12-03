import Foundation

/// Automation programs for Notes.app.
///
/// Notes exposes `plaintext` (read-only) and `body` (HTML, read-write).
/// Listing reads bulk properties once per folder rather than one call per
/// note, which is what keeps large libraries usable.
enum NotesScripts {
    /// Localised names of the "Recently Deleted" folder.
    ///
    /// Notes exposes the trash as an ordinary folder, so hiding it means
    /// matching its name. The list is compared case-insensitively; it covers
    /// every locale macOS ships plus a few generic aliases. Kept in Swift so it
    /// can be unit tested, and rendered into the script as a JSON array.
    static let trashFolderNames: [String] = [
        "recently deleted", "nylig slettet", "senast raderade", "senest slettet",
        "zuletzt gelöscht", "supprimés récemment", "eliminados recientemente",
        "eliminati di recente", "recent verwijderd", "ostatnio usunięte",
        "недавно удалённые", "apagados recentemente", "apagadas recentemente",
        "最近删除", "最近刪除", "最近削除した項目", "최근 삭제된 항목",
        "son silinenler", "äskettäin poistetut", "nedávno smazané",
        "πρόσφατα διαγραμμένα", "nemrég töröltek", "șterse recent",
        "nedávno vymazané", "เพิ่งลบ", "đã xóa gần đây", "нещодавно видалені",
        "刚刚删除", "trash", "bin", "papierkorb", "corbeille", "papelera", "cestino",
    ]

    private static var trashNamesLiteral: String {
        let data = try? JSONSerialization.data(withJSONObject: trashFolderNames)
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    private static let helpers = """
    function pushFolderTree(out, folder, accountName, parentId) {
      var id = safe(function () { return folder.id(); });
      out.push({
        spec: folder,
        id: id,
        name: safe(function () { return folder.name(); }) || '',
        account: accountName,
        parentId: parentId,
        shared: !!safe(function () { return folder.shared(); })
      });
      var children = safe(function () { return folder.folders(); }) || [];
      for (var i = 0; i < children.length; i++) {
        pushFolderTree(out, children[i], accountName, id);
      }
    }

    function collectFolders(Notes) {
      var out = [];
      // Deliberately unguarded: if Automation is denied, this throws and the
      // CLI reports PERMISSION_DENIED. Swallowing it here would turn a
      // permission failure into a convincing "no notes" empty list.
      var accounts = Notes.accounts();
      if (accounts.length === 0) {
        var top = safe(function () { return Notes.folders(); }) || [];
        for (var i = 0; i < top.length; i++) { pushFolderTree(out, top[i], null, null); }
        return out;
      }
      for (var i = 0; i < accounts.length; i++) {
        var account = accounts[i];
        var name = safe(function () { return account.name(); });
        var folders = safe(function () { return account.folders(); }) || [];
        for (var j = 0; j < folders.length; j++) {
          pushFolderTree(out, folders[j], name, null);
        }
      }
      return out;
    }

    function findFolder(Notes, id) {
      var folders = collectFolders(Notes);
      for (var i = 0; i < folders.length; i++) {
        if (folders[i].id === id) return folders[i];
      }
      return null;
    }

    function findNote(Notes, id) {
      var folders = collectFolders(Notes);
      for (var i = 0; i < folders.length; i++) {
        var spec = folders[i].spec.notes;
        var count = safe(function () { return spec.length; }) || 0;
        if (!count) continue;
        var ids = bulk(spec, 'id', count);
        for (var j = 0; j < ids.length; j++) {
          if (ids[j] === id) return { note: spec[j], folder: folders[i] };
        }
      }
      return null;
    }

    // Deleting in Notes only moves a note to the trash folder, which is still
    // enumerable, so listings hide it unless explicitly asked for.
    var trashFolderNames = \(trashNamesLiteral);

    function isTrashFolder(name) {
      var n = String(name || '').toLowerCase().trim();
      return trashFolderNames.indexOf(n) >= 0;
    }
    """

    private static func program(_ body: String) -> String {
        ScriptProgram.build(helpers: helpers, body: body)
    }

    static let folders = program("""
    function run(argv) {
      var Notes = Application('Notes');
      var folders = collectFolders(Notes);
      var out = [];
      for (var i = 0; i < folders.length; i++) {
        out.push({
          id: folders[i].id,
          name: folders[i].name,
          account: folders[i].account,
          parentId: folders[i].parentId,
          shared: folders[i].shared
        });
      }
      return JSON.stringify(out);
    }
    """)

    static let list = program("""
    function run(argv) {
      var opts = parseOptions(argv);
      var Notes = Application('Notes');
      var folders;
      if (opts.folderId) {
        var found = findFolder(Notes, opts.folderId);
        if (!found) return JSON.stringify({ error: 'FOLDER_NOT_FOUND' });
        folders = [found];
      } else {
        folders = collectFolders(Notes);
      }

      var out = [];
      for (var i = 0; i < folders.length; i++) {
        var entry = folders[i];
        if (!opts.includeDeleted && isTrashFolder(entry.name)) continue;
        var spec = entry.spec.notes;
        var count = safe(function () { return spec.length; }) || 0;
        if (!count) continue;

        var ids = bulk(spec, 'id', count);
        var names = bulk(spec, 'name', count);
        var modified = bulk(spec, 'modificationDate', count);
        var created = bulk(spec, 'creationDate', count);
        var locked = bulk(spec, 'passwordProtected', count);
        var shared = bulk(spec, 'shared', count);

        for (var j = 0; j < count; j++) {
          out.push({
            id: ids[j],
            title: names[j] || '',
            created: ms(created[j]),
            modified: ms(modified[j]),
            locked: !!locked[j],
            shared: !!shared[j],
            folderId: entry.id,
            folderName: entry.name
          });
        }
      }

      out.sort(function (a, b) { return (b.modified || 0) - (a.modified || 0); });
      if (opts.limit && opts.limit > 0 && out.length > opts.limit) out = out.slice(0, opts.limit);
      return JSON.stringify(out);
    }
    """)

    static let get = program("""
    function run(argv) {
      var opts = parseOptions(argv);
      var Notes = Application('Notes');
      var hit = findNote(Notes, opts.id);
      if (!hit) return JSON.stringify({ error: 'NOTE_NOT_FOUND' });

      var note = hit.note;
      var folder = hit.folder;
      var result = {
        id: safe(function () { return note.id(); }),
        title: safe(function () { return note.name(); }) || '',
        folderId: folder ? folder.id : null,
        folderName: folder ? folder.name : null,
        created: ms(safe(function () { return note.creationDate(); })),
        modified: ms(safe(function () { return note.modificationDate(); })),
        locked: !!safe(function () { return note.passwordProtected(); }),
        shared: !!safe(function () { return note.shared(); })
      };

      if (opts.includeBody) {
        result.bodyFormat = opts.bodyFormat === 'html' ? 'html' : 'plain';
        result.body = opts.bodyFormat === 'html'
          ? safe(function () { return note.body(); })
          : safe(function () { return note.plaintext(); });
      }

      if (opts.includeAttachments) {
        var specs = safe(function () { return note.attachments(); }) || [];
        var attachments = [];
        for (var i = 0; i < specs.length; i++) {
          var a = specs[i];
          attachments.push({
            name: safe(function () { return a.name(); }) || '',
            id: safe(function () { return a.id(); }),
            url: safe(function () { return a.url(); }) || safe(function () { return a.URL(); })
          });
        }
        result.attachments = attachments;
      }

      return JSON.stringify(result);
    }
    """)

    static let create = program("""
    function run(argv) {
      var opts = parseOptions(argv);
      var Notes = Application('Notes');

      var target = null;
      var folderId = null;
      var folderName = null;

      if (opts.folderId) {
        var found = findFolder(Notes, opts.folderId);
        if (!found) return JSON.stringify({ error: 'FOLDER_NOT_FOUND' });
        target = found.spec;
        folderId = found.id;
        folderName = found.name;
      } else {
        target = safe(function () { return Notes.defaultAccount.defaultFolder(); });
        if (!target) {
          var folders = collectFolders(Notes);
          if (folders.length) {
            target = folders[0].spec;
            folderId = folders[0].id;
            folderName = folders[0].name;
          }
        }
        if (!target) return JSON.stringify({ error: 'NO_FOLDER' });
      }

      var note = Notes.make({ new: 'note', at: target, withProperties: { body: opts.html } });
      if (!folderId) {
        var container = safe(function () { return note.container(); });
        if (container) {
          folderId = safe(function () { return container.id(); });
          folderName = safe(function () { return container.name(); });
        }
      }

      return JSON.stringify({
        id: safe(function () { return note.id(); }),
        title: safe(function () { return note.name(); }) || '',
        folderId: folderId,
        folderName: folderName
      });
    }
    """)

    static let update = program("""
    function run(argv) {
      var opts = parseOptions(argv);
      var Notes = Application('Notes');
      var hit = findNote(Notes, opts.id);
      if (!hit) return JSON.stringify({ error: 'NOTE_NOT_FOUND' });

      var note = hit.note;
      try {
        if (opts.title !== null && opts.title !== undefined) note.name = opts.title;
        if (opts.html !== null && opts.html !== undefined) {
          note.body = opts.html;
        } else if (opts.appendHtml) {
          var current = safe(function () { return note.body(); }) || '';
          note.body = current + opts.appendHtml;
        }
      } catch (e) {
        return JSON.stringify({ error: 'UPDATE_FAILED', message: String(e) });
      }

      return JSON.stringify({
        id: safe(function () { return note.id(); }),
        title: safe(function () { return note.name(); }) || ''
      });
    }
    """)

    static let delete = program("""
    function run(argv) {
      var opts = parseOptions(argv);
      var Notes = Application('Notes');
      var hit = findNote(Notes, opts.id);
      if (!hit) return JSON.stringify({ error: 'NOTE_NOT_FOUND' });
      try {
        Notes.delete(hit.note);
      } catch (e) {
        return JSON.stringify({ error: 'DELETE_FAILED', message: String(e) });
      }
      return JSON.stringify({ deleted: true, id: opts.id });
    }
    """)

    static let search = program("""
    function run(argv) {
      var opts = parseOptions(argv);
      var Notes = Application('Notes');

      var folders;
      if (opts.folderId) {
        var found = findFolder(Notes, opts.folderId);
        if (!found) return JSON.stringify({ error: 'FOLDER_NOT_FOUND' });
        folders = [found];
      } else {
        folders = collectFolders(Notes);
      }

      var needle = String(opts.query || '').toLowerCase();
      var limit = opts.limit || 50;
      var scanLimit = opts.scanLimit || 2000;
      var results = [];
      var scanned = 0;
      var truncated = false;

      for (var i = 0; i < folders.length; i++) {
        var entry = folders[i];
        if (!opts.includeDeleted && isTrashFolder(entry.name)) continue;
        var spec = entry.spec.notes;
        var count = safe(function () { return spec.length; }) || 0;
        if (!count) continue;

        var ids = bulk(spec, 'id', count);
        var names = bulk(spec, 'name', count);
        var modified = bulk(spec, 'modificationDate', count);
        var created = bulk(spec, 'creationDate', count);

        for (var j = 0; j < count; j++) {
          if (results.length >= limit) { truncated = true; break; }
          if (scanned >= scanLimit) { truncated = true; break; }
          scanned++;

          var title = names[j] || '';
          var matched = title.toLowerCase().indexOf(needle) >= 0;
          if (!matched && needle.length > 0) {
            var text = safe(function () { return spec[j].plaintext(); }) || '';
            matched = text.toLowerCase().indexOf(needle) >= 0;
          }
          if (matched) {
            results.push({
              id: ids[j],
              title: title,
              created: ms(created[j]),
              modified: ms(modified[j]),
              folderId: entry.id,
              folderName: entry.name
            });
          }
        }
        if (truncated) break;
      }

      return JSON.stringify({ results: results, scanned: scanned, truncated: truncated });
    }
    """)
}
