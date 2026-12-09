package com.projectviewer.parser;

import static java.nio.file.LinkOption.NOFOLLOW_LINKS;
import static java.nio.file.StandardOpenOption.CREATE_NEW;
import static java.nio.file.StandardOpenOption.READ;
import static java.nio.file.StandardOpenOption.SPARSE;
import static java.nio.file.StandardOpenOption.WRITE;
import static org.junit.jupiter.api.Assertions.*;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.FileSystemException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.DosFileAttributeView;
import java.nio.file.attribute.PosixFileAttributeView;
import java.nio.file.attribute.PosixFilePermissions;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.List;
import java.util.Set;
import java.util.concurrent.TimeUnit;
import java.util.stream.Collectors;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

class MppFileCommitTest {
    private static final Path FIXTURES = Path.of("../../test/fixtures/mpp");
    private static final long MAX_BYTES = 200L * 1024 * 1024;
    private static final boolean WINDOWS = System.getProperty("os.name").startsWith("Windows");
    private static final ObjectMapper JSON = new ObjectMapper();
    private static final String COMMIT = "commit-no-backup";

    @TempDir Path temp;
    private Path parent;
    private Path source;
    private Path stage;

    @BeforeEach void arrange() throws IOException {
        // Exercise spaces everywhere, backslashes on Windows, and quotes on POSIX.
        parent = Files.createDirectory(temp.resolve(WINDOWS ? "project folder" : "project \"folder\""));
        source = Files.copy(FIXTURES.resolve("project2019.mpp"), parent.resolve("original.mpp"));
        stage = Files.copy(FIXTURES.resolve("baseline.mpp"),
                Files.createTempDirectory(parent, ".projectviewer-mpp-").resolve("staged.mpp"));
    }

    @Test void probeCreatesNothingAndDoesNotChangeSource() throws Exception {
        var before = entries();
        String fingerprint = sha256(source);
        Result result = run("probe", source.toString());
        assertEquals(0, result.exitCode(), result.stderr());
        assertEquals("", result.stdout());
        assertEquals("", result.stderr());
        assertFailure("MPP_WRITE_CONFLICT", run("probe", parent.resolve("missing.mpp").toString()));
        assertFailure("MPP_WRITE_CONFLICT", run("probe", parent.toString()));
        assertEquals(fingerprint, sha256(source));
        assertEquals(before, entries());
    }

    @Test void stagesInARestrictedDirectoryBesideTheOriginal() throws Exception {
        var original = sha256(source);
        var result = run("workspace", source.toString());
        assertEquals(0, result.exitCode(), result.stderr());
        var work = Path.of(JSON.readTree(result.stdout()).get("path").asText());
        assertEquals(parent, work.getParent());
        assertTrue(Files.isDirectory(work, NOFOLLOW_LINKS));
        if (Files.getFileStore(work).supportsFileAttributeView(PosixFileAttributeView.class)) {
            assertEquals(PosixFilePermissions.fromString("rwx------"), Files.getPosixFilePermissions(work));
        }
        assertEquals(original, sha256(source));
    }

    @Test void atomicallyInstallsVerifiedBytesWithoutCreatingBackups() throws Exception {
        Path existingBackup = parent.resolve("ProjectViewer-backup-existing.mpp");
        Files.copy(source, existingBackup);
        var before = entries();
        String original = sha256(source);
        String verified = sha256(stage);
        assertSuccess(commit(original, verified));
        assertEquals(verified, sha256(source));
        assertFalse(Files.exists(stage, NOFOLLOW_LINKS));
        assertEquals(original, sha256(existingBackup));

        Files.copy(FIXTURES.resolve("resources.mpp"), stage);
        String secondVerified = sha256(stage);
        assertSuccess(commit(verified, secondVerified));
        assertEquals(secondVerified, sha256(source));
        assertFalse(Files.exists(stage, NOFOLLOW_LINKS));
        assertEquals(original, sha256(existingBackup));
        before.remove(stage);
        assertEquals(before, entries());
    }

    @Test void rejectsTheLegacyCommitCommandWithoutReplacingTheSource() throws Exception {
        var before = entries();
        String original = sha256(source), verified = sha256(stage);
        assertFailure("MPP_WRITE_COMMIT", run("commit", source.toString(), stage.toString(), original, verified));
        assertEquals(original, sha256(source));
        assertEquals(verified, sha256(stage));
        assertEquals(before, entries());
    }

    @Test void rejectsAChangedOriginalEvenIfItsLengthAndTimestampMatch() throws Exception {
        var before = entries();
        String expected = sha256(source);
        var modifiedTime = Files.getLastModifiedTime(source);
        byte[] edited = Files.readAllBytes(source);
        edited[edited.length - 1] ^= 1;
        Files.write(source, edited);
        Files.setLastModifiedTime(source, modifiedTime);
        String verified = sha256(stage);
        assertFailure("MPP_WRITE_CONFLICT", commit(expected, verified));
        assertArrayEquals(edited, Files.readAllBytes(source));
        assertEquals(verified, sha256(stage));
        assertEquals(before, entries());
    }

    @Test void rejectsAnUnverifiedStageAndMalformedFingerprints() throws Exception {
        var before = entries();
        String original = sha256(source);
        String stageDigest = sha256(stage);
        assertFailure("MPP_WRITE_VERIFY", commit(original, "0".repeat(64)));
        assertFailure("MPP_WRITE_VERIFY", commit(original, "not-a-sha256"));
        assertEquals(original, sha256(source));
        assertEquals(stageDigest, sha256(stage));
        assertEquals(before, entries());
    }

    @Test void rejectsSymlinksWithoutChangingTargets() throws Exception {
        String original = sha256(source);
        String stageDigest = sha256(stage);
        Path sourceLink = parent.resolve("source-link.mpp");
        Path stageLink = stage.resolveSibling("staged-link.mpp");
        try {
            Files.createSymbolicLink(sourceLink, source);
            Files.createSymbolicLink(stageLink, stage);
        } catch (FileSystemException | UnsupportedOperationException error) {
            assumeTrue(false, "Cannot create symbolic links on this filesystem");
        }
        var before = entries();
        assertFailure("MPP_WRITE_CONFLICT", run("probe", sourceLink.toString()));
        assertFailure("MPP_WRITE_CONFLICT", run(COMMIT, sourceLink.toString(), stage.toString(), original, stageDigest));
        assertFailure("MPP_WRITE_VERIFY", run(COMMIT, source.toString(), stageLink.toString(), original, stageDigest));
        assertTrue(Files.isSymbolicLink(sourceLink));
        assertTrue(Files.isSymbolicLink(stageLink));
        assertEquals(original, sha256(source));
        assertEquals(stageDigest, sha256(stage));
        assertEquals(before, entries());
    }

    @Test void rejectsUsingTheOriginalAsItsOwnStage() throws Exception {
        var before = entries();
        String fingerprint = sha256(source);
        assertFailure("MPP_WRITE_VERIFY", run(COMMIT, source.toString(), source.toString(), fingerprint, fingerprint));
        assertEquals(fingerprint, sha256(source));
        assertEquals(before, entries());
    }

    @Test void rejectsAnOriginalAlreadyLockedByAnotherProcess() throws Exception {
        var before = entries();
        String original = sha256(source);
        String stageDigest = sha256(stage);
        try (FileChannel channel = FileChannel.open(source, READ, WRITE);
             var lock = channel.tryLock(0, 1, false)) {
            assumeTrue(lock != null, "Test could not obtain an OS file lock");
            assertFailure("MPP_WRITE_LOCKED", run("probe", source.toString()));
            assertFailure("MPP_WRITE_LOCKED", commit(original, stageDigest));
        }
        assertEquals(original, sha256(source));
        assertEquals(stageDigest, sha256(stage));
        assertEquals(before, entries());
    }

    @Test void refusesReadOnlySourceWithoutChangingPermissions() throws Exception {
        var before = entries();
        String original = sha256(source);
        String stageDigest = sha256(stage);
        if (Files.getFileStore(source).supportsFileAttributeView(PosixFileAttributeView.class)) {
            var mode = Files.getPosixFilePermissions(source);
            var readOnly = PosixFilePermissions.fromString("r--------");
            Files.setPosixFilePermissions(source, readOnly);
            try {
                assertReadOnlyFailure(original, stageDigest);
                assertEquals(readOnly, Files.getPosixFilePermissions(source));
            } finally {
                Files.setPosixFilePermissions(source, mode);
            }
        } else {
            assumeTrue(Files.getFileStore(source).supportsFileAttributeView(DosFileAttributeView.class));
            var dos = Files.getFileAttributeView(source, DosFileAttributeView.class);
            dos.setReadOnly(true);
            try {
                assertReadOnlyFailure(original, stageDigest);
                assertTrue(dos.readAttributes().isReadOnly());
            } finally {
                dos.setReadOnly(false);
            }
        }
        assertEquals(original, sha256(source));
        assertEquals(stageDigest, sha256(stage));
        assertEquals(before, entries());
    }

    @Test void preservesRestrictivePosixPermissionsOnReplacement() throws Exception {
        assumeTrue(Files.getFileStore(source).supportsFileAttributeView(PosixFileAttributeView.class));
        var permissions = PosixFilePermissions.fromString("rw-------");
        var owner = Files.getOwner(source);
        Files.setPosixFilePermissions(source, permissions);
        Files.setPosixFilePermissions(stage, PosixFilePermissions.fromString("rw-r--r--"));
        assertSuccess(commit(sha256(source), sha256(stage)));
        assertEquals(permissions, Files.getPosixFilePermissions(source));
        assertEquals(owner, Files.getOwner(source));
    }

    @Test void rejectsFilesAboveTheSizeLimitWithoutRewritingTheSource() throws Exception {
        assumeTrue(Files.getFileStore(source).supportsFileAttributeView(PosixFileAttributeView.class),
                "Only exercise sparse-file creation on POSIX filesystems");
        var before = entries();
        String original = sha256(source);
        String stageDigest = sha256(stage);
        Path large = stage.resolveSibling("oversize.mpp");
        try (FileChannel channel = FileChannel.open(large, CREATE_NEW, WRITE, SPARSE)) {
            channel.position(MAX_BYTES);
            channel.write(ByteBuffer.wrap(new byte[]{1}));
        }
        assertFailure("MPP_RESOURCE_LIMIT", run("probe", large.toString()));
        assertFailure("MPP_RESOURCE_LIMIT", run(COMMIT, source.toString(), large.toString(), original, stageDigest));
        assertFailure("MPP_RESOURCE_LIMIT", run(COMMIT, large.toString(), stage.toString(), original, stageDigest));
        assertEquals(original, sha256(source));
        assertEquals(stageDigest, sha256(stage));
        assertEquals(MAX_BYTES + 1, Files.size(large));
        before.add(large);
        assertEquals(before, entries());
    }

    private void assertReadOnlyFailure(String original, String stageDigest) throws Exception {
        assertFailure("MPP_WRITE_PERMISSIONS", run("probe", source.toString()));
        assertFailure("MPP_WRITE_PERMISSIONS", commit(original, stageDigest));
    }

    private Result commit(String original, String verified) throws Exception {
        return run(COMMIT, source.toString(), stage.toString(), original, verified);
    }

    private static void assertSuccess(Result result) throws IOException {
        assertEquals(0, result.exitCode(), result.stderr());
        assertEquals("", result.stderr());
        assertEquals(1, result.stdout().lines().count());
        var json = JSON.readTree(result.stdout());
        assertEquals(1, json.size());
        assertEquals(JSON.getNodeFactory().booleanNode(true), json.get("committed"));
    }

    private static void assertFailure(String expected, Result result) {
        assertNotEquals(0, result.exitCode());
        assertEquals("", result.stdout());
        assertEquals(expected + System.lineSeparator(), result.stderr());
    }

    private Set<Path> entries() throws IOException {
        try (var stream = Files.walk(parent)) {
            return stream.collect(Collectors.toSet());
        }
    }

    private static String sha256(Path path) throws Exception {
        return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(Files.readAllBytes(path)));
    }

    private static Result run(String... args) throws Exception {
        String java = Path.of(System.getProperty("java.home"), "bin", WINDOWS ? "java.exe" : "java").toString();
        String classpath = Path.of(MppFileCommit.class.getProtectionDomain().getCodeSource().getLocation().toURI()).toString();
        var command = new ArrayList<>(List.of(java, "-cp", classpath, MppFileCommit.class.getName()));
        command.addAll(List.of(args));
        Process process = new ProcessBuilder(command).start();
        try {
            assertTrue(process.waitFor(20, TimeUnit.SECONDS), "MppFileCommit did not exit");
            return new Result(process.exitValue(),
                    new String(process.getInputStream().readAllBytes(), StandardCharsets.UTF_8),
                    new String(process.getErrorStream().readAllBytes(), StandardCharsets.UTF_8));
        } finally {
            if (process.isAlive()) process.destroyForcibly();
        }
    }

    private record Result(int exitCode, String stdout, String stderr) { }
}
