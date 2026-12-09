package com.projectviewer.parser;

import static java.nio.file.LinkOption.NOFOLLOW_LINKS;
import static java.nio.file.StandardCopyOption.ATOMIC_MOVE;
import static java.nio.file.StandardOpenOption.CREATE_NEW;
import static java.nio.file.StandardOpenOption.DELETE_ON_CLOSE;
import static java.nio.file.StandardOpenOption.READ;
import static java.nio.file.StandardOpenOption.WRITE;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.channels.FileLock;
import java.nio.channels.OverlappingFileLockException;
import java.nio.charset.StandardCharsets;
import java.nio.file.AccessDeniedException;
import java.nio.file.FileAlreadyExistsException;
import java.nio.file.FileSystemException;
import java.nio.file.Files;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.nio.file.attribute.AclEntry;
import java.nio.file.attribute.AclEntryFlag;
import java.nio.file.attribute.AclEntryPermission;
import java.nio.file.attribute.AclEntryType;
import java.nio.file.attribute.AclFileAttributeView;
import java.nio.file.attribute.BasicFileAttributes;
import java.nio.file.attribute.DosFileAttributeView;
import java.nio.file.attribute.FileAttribute;
import java.nio.file.attribute.GroupPrincipal;
import java.nio.file.attribute.PosixFileAttributeView;
import java.nio.file.attribute.PosixFilePermission;
import java.nio.file.attribute.PosixFilePermissions;
import java.nio.file.attribute.UserPrincipal;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;
import java.util.List;
import java.util.Objects;
import java.util.Set;

/** Filesystem-only final step: Dart supplies the fingerprint of the independently verified stage. */
public final class MppFileCommit {
    private static final long MAX_BYTES = 200L * 1024 * 1024;
    private static final HexFormat HEX = HexFormat.of();
    private static final String CONFLICT = "MPP_WRITE_CONFLICT";
    private static final String LOCKED = "MPP_WRITE_LOCKED";
    private static final String PERMISSIONS = "MPP_WRITE_PERMISSIONS";
    private static final String VERIFY = "MPP_WRITE_VERIFY";
    private static final String COMMIT = "MPP_WRITE_COMMIT";
    private static final String LIMIT = "MPP_RESOURCE_LIMIT";

    private MppFileCommit() { }

    public static void main(String[] args) {
        String result = null;
        try {
            if (args.length == 2 && args[0].equals("probe")) {
                probe(path(args[1]));
            } else if (args.length == 2 && args[0].equals("workspace")) {
                result = pathJson("path", createWorkspace(path(args[1])));
            } else if (args.length == 5 && args[0].equals("commit-no-backup")) {
                commit(path(args[1]), path(args[2]), digest(args[3]), digest(args[4]));
                result = "{\"committed\":true}";
            } else {
                throw new Failure(COMMIT);
            }
        } catch (Failure error) {
            fail(error.getMessage());
        } catch (AccessDeniedException | SecurityException error) {
            fail(PERMISSIONS);
        } catch (IOException | RuntimeException error) {
            fail(COMMIT);
        }
        if (result != null) System.out.println(result);
    }

    private static void fail(String code) {
        System.err.println(code);
        System.exit(1);
    }

    private static Path path(String arg) {
        return Path.of(arg).toAbsolutePath();
    }

    private static byte[] digest(String hex) throws Failure {
        if (hex.length() != 64) throw new Failure(VERIFY);
        try {
            return HEX.parseHex(hex);
        } catch (IllegalArgumentException error) {
            throw new Failure(VERIFY);
        }
    }

    private static void probe(Path source) throws IOException {
        var before = snapshot(source, CONFLICT);
        if (!Files.isWritable(source.getParent())) throw new Failure(PERMISSIONS);
        try (FileChannel channel = openOriginal(source)) {
            lock(channel);
            checkSnapshot(source, before, channel, CONFLICT);
            Permissions.read(source);
        }
    }

    static Path createWorkspace(Path source) throws IOException {
        snapshot(source, CONFLICT);
        Path parent = source.getParent();
        var store = Files.getFileStore(parent);
        if (store.supportsFileAttributeView(PosixFileAttributeView.class)) {
            return Files.createTempDirectory(parent, ".projectviewer-mpp-",
                    PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rwx------")));
        }
        if (!store.supportsFileAttributeView(AclFileAttributeView.class)) throw new Failure(PERMISSIONS);
        // Check the actual ACL after creation; an NTFS parent can contribute inherited entries.
        var lookup = parent.getFileSystem().getUserPrincipalLookupService();
        String name = System.getProperty("user.name");
        String domain = System.getenv("USERDOMAIN");
        UserPrincipal user;
        try {
            user = lookup.lookupPrincipalByName(domain == null || name.contains("\\") ? name : domain + "\\" + name);
        } catch (java.nio.file.attribute.UserPrincipalNotFoundException error) {
            user = lookup.lookupPrincipalByName(name);
        }
        var restricted = List.of(AclEntry.newBuilder().setType(AclEntryType.ALLOW).setPrincipal(user)
                .setPermissions(Set.of(AclEntryPermission.values()))
                .setFlags(AclEntryFlag.FILE_INHERIT, AclEntryFlag.DIRECTORY_INHERIT).build());
        Path work = Files.createTempDirectory(parent, ".projectviewer-mpp-", aclAttribute(restricted));
        try {
            var view = Files.getFileAttributeView(work, AclFileAttributeView.class, NOFOLLOW_LINKS);
            view.setAcl(restricted);
            if (!view.getAcl().equals(restricted)) throw new Failure(PERMISSIONS);
            return work;
        } catch (IOException | RuntimeException error) {
            deleteQuietly(work); // No project data has been written yet.
            throw new Failure(PERMISSIONS);
        }
    }

    private static FileAttribute<List<AclEntry>> aclAttribute(List<AclEntry> acl) {
        return new FileAttribute<>() {
            @Override public String name() { return "acl:acl"; }
            @Override public List<AclEntry> value() { return acl; }
        };
    }

    private static void commit(Path source, Path stage, byte[] expectedOriginal, byte[] expectedStage)
            throws IOException {
        BasicFileAttributes originalBefore = snapshot(source, CONFLICT);
        BasicFileAttributes stageBefore = snapshot(stage, VERIFY);
        if (originalBefore.size() == 0) throw new Failure(CONFLICT);
        if (stageBefore.size() == 0) throw new Failure(VERIFY);

        // Reject even hard-link aliases before opening or changing permissions on the stage.
        if (Files.isSameFile(source, stage)) throw new Failure(VERIFY);
        Permissions permissions = Permissions.read(source);
        Path parent = source.getParent();
        FileChannel commitLock = null;
        FileChannel original = null;
        try {
            boolean windows = source.getFileSystem().getSeparator().equals("\\");
            if (windows) commitLock = lockWindowsCommit(source);
            original = openOriginal(source);
            FileLock lock = lock(original);
            checkSnapshot(source, originalBefore, original, CONFLICT);
            try (FileChannel staged = openExisting(stage, VERIFY)) {
                checkSnapshot(stage, stageBefore, staged, VERIFY);
                checkDigest(staged, expectedStage, VERIFY);
                // Read from the locked handle; a separate handle may not read the range on Windows.
                checkDigest(original, expectedOriginal, CONFLICT);
                checkSnapshot(stage, stageBefore, staged, VERIFY);
                permissions.apply(stage);
                staged.force(true);
            }

            checkSnapshot(stage, stageBefore, VERIFY);
            if (!permissions.equals(Permissions.read(source))) throw new Failure(CONFLICT);
            if (!lock.isValid()) throw new Failure(LOCKED);
            checkSnapshot(source, originalBefore, original, CONFLICT);
            // These are best-effort identity/time/size checks, not a portable compare-and-swap.
            // Windows rename cannot replace a target whose data handle is still open.
            // The sibling lock serializes our writers while the source handle is closed.
            if (windows) {
                original.close();
                original = null;
                checkSnapshot(source, originalBefore, CONFLICT);
            }
            // Current OpenJDK uses rename / MoveFileEx with replacement; other providers may refuse.
            Files.move(stage, source, ATOMIC_MOVE);
            try { forceDirectory(parent); } catch (IOException | RuntimeException ignored) { }
        } finally {
            // An error closing a handle must not misreport a committed save.
            closeQuietly(original); // Also releases the source's lock.
            closeQuietly(commitLock);
        }
    }

    private static FileChannel lockWindowsCommit(Path source) throws IOException {
        // A separate handle is required on Windows: it cannot be the rename target.
        // CREATE_NEW excludes other writers; the OS removes this empty marker on close.
        var name = source.getFileName().toString().toUpperCase(java.util.Locale.ROOT);
        var key = HEX.formatHex(sha256().digest(name.getBytes(StandardCharsets.UTF_8)));
        var marker = source.resolveSibling(".projectviewer-" + key + ".lock");
        try {
            return FileChannel.open(marker, WRITE, CREATE_NEW, DELETE_ON_CLOSE, NOFOLLOW_LINKS);
        } catch (FileAlreadyExistsException error) {
            throw new Failure(LOCKED);
        }
    }

    private static FileChannel openOriginal(Path path) throws IOException {
        try {
            return openExisting(path, CONFLICT);
        } catch (AccessDeniedException error) {
            throw error;
        } catch (FileSystemException error) {
            // The Windows provider uses a generic FileSystemException for sharing violations.
            // Do not depend on the OS error string (which may be localized).
            if (path.getFileSystem().getSeparator().equals("\\")) throw new Failure(LOCKED);
            throw error;
        }
    }

    private static FileChannel openExisting(Path path, String changed) throws IOException {
        try {
            // No CREATE or TRUNCATE. In particular, keep Windows' default share-delete mode.
            return FileChannel.open(path, READ, WRITE, NOFOLLOW_LINKS);
        } catch (NoSuchFileException error) {
            throw new Failure(changed);
        }
    }

    private static FileLock lock(FileChannel channel) throws Failure {
        try {
            FileLock lock = channel.tryLock();
            if (lock != null) return lock;
        } catch (IOException | OverlappingFileLockException error) {
            throw new Failure(LOCKED);
        }
        throw new Failure(LOCKED);
    }

    private static BasicFileAttributes snapshot(Path path, String changed) throws IOException {
        try {
            BasicFileAttributes attributes = Files.readAttributes(path, BasicFileAttributes.class, NOFOLLOW_LINKS);
            if (!attributes.isRegularFile() || attributes.isSymbolicLink()) throw new Failure(changed);
            checkSize(attributes.size());
            return attributes;
        } catch (NoSuchFileException error) {
            throw new Failure(changed);
        }
    }

    private static void checkSnapshot(Path path, BasicFileAttributes before, FileChannel channel, String changed)
            throws IOException {
        long openSize = channel.size();
        checkSize(openSize);
        if (openSize != before.size()) throw new Failure(changed);
        checkSnapshot(path, before, changed);
    }

    private static void checkSnapshot(Path path, BasicFileAttributes before, String changed) throws IOException {
        BasicFileAttributes now = snapshot(path, changed);
        // Ignore lastAccessTime: our own reads can update it. Some providers have no fileKey.
        if (now.size() != before.size() || !Objects.equals(now.fileKey(), before.fileKey())
                || !now.lastModifiedTime().equals(before.lastModifiedTime())
                || !now.creationTime().equals(before.creationTime())) {
            throw new Failure(changed);
        }
    }

    private static void checkSize(long size) throws Failure {
        if (size > MAX_BYTES) throw new Failure(LIMIT);
    }

    private static MessageDigest sha256() {
        try {
            return MessageDigest.getInstance("SHA-256");
        } catch (NoSuchAlgorithmException error) {
            throw new IllegalStateException(error);
        }
    }

    private static void checkDigest(FileChannel input, byte[] expected, String mismatch) throws IOException {
        MessageDigest digest = sha256();
        ByteBuffer buffer = ByteBuffer.allocate(64 * 1024);
        long total = 0;
        int read;
        while ((read = input.read(buffer)) != -1) {
            total += read;
            checkSize(total);
            buffer.flip();
            digest.update(buffer);
            buffer.clear();
        }
        if (!MessageDigest.isEqual(digest.digest(), expected)) throw new Failure(mismatch);
    }

    private record Permissions(Set<PosixFilePermission> mode, UserPrincipal owner,
                               GroupPrincipal group, List<AclEntry> acl) {
        static Permissions read(Path source) throws IOException {
            try {
                var posix = Files.getFileAttributeView(source, PosixFileAttributeView.class, NOFOLLOW_LINKS);
                if (posix != null) {
                    var attributes = posix.readAttributes();
                    var mode = attributes.permissions();
                    if (!mode.contains(PosixFilePermission.OWNER_WRITE)
                            && !mode.contains(PosixFilePermission.GROUP_WRITE)
                            && !mode.contains(PosixFilePermission.OTHERS_WRITE)) {
                        throw new Failure(PERMISSIONS);
                    }
                    return new Permissions(mode, attributes.owner(), attributes.group(), null);
                }
                var dos = Files.getFileAttributeView(source, DosFileAttributeView.class, NOFOLLOW_LINKS);
                if (dos != null && dos.readAttributes().isReadOnly()) throw new Failure(PERMISSIONS);
                var acl = Files.getFileAttributeView(source, AclFileAttributeView.class, NOFOLLOW_LINKS);
                if (acl != null && Files.getFileStore(source).supportsFileAttributeView(AclFileAttributeView.class)) {
                    return new Permissions(null, acl.getOwner(), null, acl.getAcl());
                }
                return new Permissions(null, null, null, null);
            } catch (NoSuchFileException error) {
                throw new Failure(CONFLICT);
            }
        }

        void apply(Path path) throws Failure {
            try {
                if (mode != null) {
                    var view = Files.getFileAttributeView(path, PosixFileAttributeView.class, NOFOLLOW_LINKS);
                    var attributes = view.readAttributes();
                    if (!owner.equals(attributes.owner())) view.setOwner(owner);
                    if (!group.equals(attributes.group())) view.setGroup(group);
                    view.setPermissions(mode);
                } else if (acl != null) {
                    var view = Files.getFileAttributeView(path, AclFileAttributeView.class, NOFOLLOW_LINKS);
                    // Apply the ACL while we still own the file and can set its DACL.
                    view.setAcl(acl);
                    if (!owner.equals(view.getOwner())) view.setOwner(owner);
                }
            } catch (IOException | RuntimeException error) {
                throw new Failure(PERMISSIONS);
            }
        }
    }

    private static String pathJson(String field, Path value) {
        StringBuilder output = new StringBuilder("{\"").append(field).append("\":\"");
        String path = value.toString();
        for (int i = 0; i < path.length(); i++) {
            char c = path.charAt(i);
            if (c == '"' || c == '\\') output.append('\\').append(c);
            else if (c < 0x20 || c > 0x7e) output.append("\\u").append(HEX.toHexDigits(c));
            else output.append(c);
        }
        return output.append("\"}").toString();
    }

    private static void forceDirectory(Path directory) throws IOException {
        // Java cannot open a directory channel on Windows. On POSIX, sync the replacement entry.
        if (directory.getFileSystem().getSeparator().equals("\\")) return;
        try (FileChannel channel = FileChannel.open(directory, READ)) {
            channel.force(true);
        }
    }

    private static void deleteQuietly(Path path) {
        if (path == null) return;
        try { Files.deleteIfExists(path); } catch (IOException | RuntimeException ignored) { }
    }

    private static void closeQuietly(FileChannel channel) {
        if (channel == null) return;
        try { channel.close(); } catch (IOException | RuntimeException ignored) { }
    }

    private static final class Failure extends IOException {
        private static final long serialVersionUID = 1L;

        private Failure(String code) { super(code); }
    }
}
