// Snapshot before Git runs so edits during sync invalidate the next lookup.
// Compare directories as well as files to catch additions, deletions and renames.
use std::fs;
use std::io::{self, BufRead, Read, Write};
use std::os::unix::fs::MetadataExt;
use std::path::{Component, Path, PathBuf};

#[derive(PartialEq)]
struct Stamp(u64, u64, i64, i64, i64, i64);

fn stamp(meta: &fs::Metadata) -> Stamp {
    Stamp(meta.ino(), meta.len(), meta.ctime(), meta.ctime_nsec(),
          meta.mtime(), meta.mtime_nsec())
}

type Entry = (PathBuf, Stamp);

fn collect(path: &Path, entries: &mut Vec<Entry>) -> io::Result<()> {
    let meta = path.symlink_metadata()?;
    if entries.len() >= 30000 {
        return Err(io::Error::other("Use Git for large trees"));
    }
    entries.push((path.to_owned(), stamp(&meta)));
    if meta.is_dir() {
        for child in fs::read_dir(path)? {
            let child = child?;
            if child.file_name() != ".git" {
                collect(&child.path(), entries)?;
            }
        }
    }
    Ok(())
}

fn unchanged(entries: &[Entry]) -> bool {
    std::thread::scope(|scope| {
        let workers: Vec<_> = entries.chunks(entries.len().div_ceil(4))
            .map(|chunk| scope.spawn(move || chunk.iter().all(|(path, old)| {
                path.symlink_metadata().is_ok_and(|meta| stamp(&meta) == *old)
            }))).collect();
        workers.into_iter().all(|w| w.join().unwrap())
    })
}

fn watch(root: &Path) -> io::Result<()> {
    let mut entries = Vec::new();
    for line in io::stdin().lock().lines() {
        line?;
        if !entries.is_empty() && unchanged(&entries) {
            println!("clean");
        } else {
            entries.clear();
            if collect(root, &mut entries).is_err() {
                println!("fallback");
                return Ok(());
            }
            println!("dirty");
        }
        io::stdout().flush()?;
    }
    Ok(())
}

fn copy_one(src: &Path, dst: &Path, name: &str) -> io::Result<()> {
    let rel = Path::new(name);
    if name.is_empty() || !rel.components().all(|c| matches!(c, Component::Normal(_))) {
        return Err(io::Error::other("Invalid relative path"));
    }
    let from = src.join(rel);
    let to = dst.join(rel);
    if fs::canonicalize(&from)? != from || !from.is_file() {
        return Err(io::Error::other("Unsafe mirror source"));
    }
    // The private destination is empty and Gradle has not started yet.
    fs::create_dir_all(to.parent().unwrap())?;
    fs::copy(from, to)?;
    Ok(())
}

fn main() -> io::Result<()> {
    let args: Vec<_> = std::env::args_os().collect();
    let root = Path::new(&args[2]);
    if args[1] == "watch" {
        return watch(root);
    }
    let dst = Path::new(&args[3]);
    assert!(args[1] == "copy" && dst.symlink_metadata()?.is_dir() && fs::read_dir(dst)?.next().is_none());
    let mut input = String::new();
    io::stdin().read_to_string(&mut input)?;
    let names: Vec<_> = input.split_terminator('\0').collect();
    std::thread::scope(|scope| {
        let mut workers = Vec::new();
        for chunk in names.chunks(names.len().div_ceil(4).max(1)) {
            workers.push(scope.spawn(move || {
                chunk.iter().try_for_each(|name| copy_one(root, dst, name))
            }));
        }
        for worker in workers {
            worker.join().unwrap()?;
        }
        Ok(())
    })
}
