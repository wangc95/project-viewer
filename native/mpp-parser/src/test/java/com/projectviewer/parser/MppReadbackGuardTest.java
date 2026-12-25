package com.projectviewer.parser;

import static org.junit.jupiter.api.Assertions.*;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.DayOfWeek;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.mpxj.CalendarType;
import org.mpxj.Duration;
import org.mpxj.LocalDateRange;
import org.mpxj.LocalTimeRange;
import org.mpxj.ProjectCalendar;
import org.mpxj.ProjectFile;
import org.mpxj.Relation;
import org.mpxj.RelationType;
import org.mpxj.Resource;
import org.mpxj.ResourceType;
import org.mpxj.Task;
import org.mpxj.TaskMode;

class MppReadbackGuardTest {
    private static final Path FIXTURES = Path.of("../../test/fixtures/mpp").toAbsolutePath();
    private static final ObjectMapper JSON = new ObjectMapper();
    private static final LocalDateTime START = LocalDateTime.of(2026, 11, 4, 8, 0);
    private static final LocalDateTime FINISH = LocalDateTime.of(2026, 11, 6, 17, 0);
    private static final org.mpxj.TimeUnit HOURS = org.mpxj.TimeUnit.HOURS;
    private static final String RENAME = "{\"operation\":\"edit\",\"uid\":12,\"name\":\"Ship revised\"}";
    private static final String DELETE = "{\"operation\":\"delete\",\"uid\":12}";
    private static final String ADD = """
        {"operation":"add","name":"新任务","start":"2026-11-04","finish":"2026-11-06","progress":25,"notes":"One\\nTwo"}
        """;

    @TempDir Path temp;

    @Test void addsExactlyOneTopLevelTaskAndValidatesEveryRequestedField() throws Exception {
        ProjectFile before = project(), after = project();
        Task task = add(after.getTaskByUniqueID(0).addTask(), 80, 1, "新任务");
        task.setPercentageComplete(25.0);
        task.setNotes("One\r\nTwo");
        task.setStart(START.withHour(10)); // User edits days, not times.
        task.addResourceAssignment(null);  // MPXJ can represent an unassigned task this way in MPP.
        verify(before, after, ADD, 80);
        for (String invalid : new String[] {
            ADD.replace("新任务", "Other"), ADD.replace("11-04", "11-05"), ADD.replace("11-06", "11-07"),
            ADD.replace(":25", ":26"), ADD.replace("Two", "Three"),
        }) {
            assertThrows(IOException.class, () -> verify(before, after, invalid, 80));
        }
        assertThrows(IOException.class, () -> verify(before, after, ADD, 12));
        task.setPercentageComplete(25.5);
        assertThrows(IOException.class, () -> verify(before, after, ADD, 80));
    }

    @Test void rejectsAddUnderAnotherTaskOrWithAnUnexpectedResource() throws Exception {
        ProjectFile before = project(), nested = project();
        add(nested.getTaskByUniqueID(10).addTask(), 80, 2, "new");
        String change = """
            {"operation":"add","name":"new","start":"2026-11-04","finish":"2026-11-06","progress":0}
            """;
        assertThrows(IOException.class, () -> verify(before, nested, change, 80));
        ProjectFile after = project();
        Task added = add(after.getTaskByUniqueID(0).addTask(), 80, 1, "new");
        verify(before, after, change, 80);
        added.setNotes("not empty");
        assertThrows(IOException.class, () -> verify(before, after, change, 80));
        added.setNotes("");
        added.addResourceAssignment(after.getResourceByUniqueID(21));
        assertThrows(IOException.class, () -> verify(before, after, change, 80));
    }

    @Test void addsAnOrdinaryTaskUnderTheRequestedSummaryWithoutReorderingSiblings() throws Exception {
        ProjectFile before = project(), after = project();
        Task parent = after.getTaskByUniqueID(10);
        Task task = add(parent.addTask(), 80, 2, "新任务");
        task.setNotes("One\nTwo");
        task.setPercentageComplete(25);
        String change = ADD.replace("\"operation\":\"add\"", "\"operation\":\"add\",\"parentUid\":10");
        parent.setPercentageComplete(15);
        after.getTaskByUniqueID(0).setWork(Duration.getInstance(48, HOURS));
        verify(before, after, change, 80);

        task.setOutlineLevel(1);
        assertDiagnostic("TASK", before, after, change, 80);
        task.setOutlineLevel(2);
        Collections.swap(parent.getChildTasks(), 0, 1);
        assertDiagnostic("TASK", before, after, change, 80);
        Collections.swap(parent.getChildTasks(), 0, 1);
        after.getTaskByUniqueID(40).setStart(START);
        assertDiagnostic("TASK", before, after, change, 80);
        after.getTaskByUniqueID(40).setStart(null);
        move(task, after.getTaskByUniqueID(40)); // A leaf cannot be promoted to invent a destination summary.
        assertDiagnostic("TASK", before, after, change.replace(":10", ":40"), 80);
    }

    @Test void movesALeafBetweenSummaryBranchesAndAllowsOnlyAncestorRollups() throws Exception {
        ProjectFile before = nestedProject(), after = nestedProject();
        String change = """
            {"operation":"edit","uid":12,"parentUid":51,"name":"Reassigned"}
            """;
        Task target = after.getTaskByUniqueID(12);
        Task formerParent = after.getTaskByUniqueID(10);
        Task newParent = after.getTaskByUniqueID(51);
        move(target, newParent);
        assertFalse(formerParent.getSummary()); // Its only child left.
        target.setName("Reassigned");
        formerParent.setWork(Duration.getInstance(0, HOURS));
        newParent.setWork(Duration.getInstance(48, HOURS));
        after.getTaskByUniqueID(50).setStart(START.minusDays(1));
        after.getTaskByUniqueID(0).setPercentageComplete(10);
        verify(before, after, change, 12);

        target.setOutlineLevel(2);
        assertDiagnostic("TASK", before, after, change, 12);
        target.setOutlineLevel(3);
        target.setBaselineStart(null);
        assertDiagnostic("TASK", before, after, change, 12);
        target.setBaselineStart(START);
        target.setStart(START.plusMinutes(1));
        assertDiagnostic("TASK", before, after, change, 12);
        target.setStart(START);
        after.getTaskByUniqueID(11).setWork(Duration.getInstance(12, HOURS));
        assertDiagnostic("TASK", before, after, change, 12);
        after.getTaskByUniqueID(11).setWork(Duration.getInstance(24, HOURS));
        after.getTaskByUniqueID(50).setSummary(false); // Still has a child.
        assertDiagnostic("TASK", before, after, change, 12);
    }

    @Test void movesALeafToTheProjectLevelWithOrWithoutTheProjectSummaryTask() throws Exception {
        String change = """
            {"operation":"edit","uid":12,"parentUid":0}
            """;
        ProjectFile before = project(), after = project();
        move(after.getTaskByUniqueID(12), after.getTaskByUniqueID(0));
        verify(before, after, change, 12);
        assertDiagnostic("TASK", before, after, "{\"operation\":\"edit\",\"uid\":12,\"name\":\"Ship\"}", 12);
        after.getTaskByUniqueID(10).setSummary(false); // UID 11 remains a child.
        assertDiagnostic("TASK", before, after, change, 12);

        ProjectFile bareBefore = new ProjectFile(), bareAfter = new ProjectFile();
        for (ProjectFile project : List.of(bareBefore, bareAfter)) {
            project.getProjectProperties().setMppFileType(14);
            Task summary = add(project.addTask(), 10, 1, "Heading");
            add(summary.addTask(), 12, 2, "Ship");
        }
        move(bareAfter.getTaskByUniqueID(12), null);
        verify(bareBefore, bareAfter, change, 12);
    }

    @Test void doesNotReparentAnExistingSummary() {
        ProjectFile before = nestedProject(), after = nestedProject();
        Task summary = after.getTaskByUniqueID(10);
        move(summary, after.getTaskByUniqueID(50));
        summary.getChildTasks().get(0).setOutlineLevel(3);
        assertDiagnostic("TASK", before, after, "{\"operation\":\"edit\",\"uid\":10,\"parentUid\":50}", 10);
    }

    @Test void addsATopLevelSummaryAndMovesOnlyTheRequestedExistingLeaf() throws Exception {
        ProjectFile before = project(), after = project();
        Task root = after.getTaskByUniqueID(0);
        Task summary = add(root.addTask(), 80, 1, "Phase");
        summary.setNotes("First step");
        Task child = after.getTaskByUniqueID(12);
        move(child, summary);
        String change = """
            {"operation":"add","kind":"summary","name":"Phase","notes":"First step","childUid":12}
            """;
        after.getTaskByUniqueID(10).setFinish(FINISH.minusDays(1));
        verify(before, after, change, 80);
        assertDiagnostic("TASK", before, after, change.replace(":12", ":11"), 80);
        summary.setSummary(false);
        assertDiagnostic("TASK", before, after, change, 80);
        summary.setSummary(true);
        move(summary, after.getTaskByUniqueID(10));
        child.setOutlineLevel(3);
        assertDiagnostic("TASK", before, after, change, 80);
        move(summary, root);
        child.setOutlineLevel(2);
        move(after.getTaskByUniqueID(11), summary);
        assertDiagnostic("TASK", before, after, change, 80);
    }

    @Test void infersExactlyOneNewSummaryChildUidAndChecksItsScalarFields() throws Exception {
        ProjectFile before = project(), after = project();
        Task root = after.getTaskByUniqueID(0);
        Task summary = add(root.addTask(), 80, 1, "Phase");
        String change = """
            {"operation":"add","kind":"summary","name":"Phase","child":%s}
            """.formatted(ADD.strip());
        assertDiagnostic("TASK", before, after, change, 80); // Summary UID alone is not enough.
        Task child = add(summary.addTask(), 97, 2, "新任务");
        child.setNotes("One\nTwo");
        child.setPercentageComplete(25);
        verify(before, after, change, 80);
        assertDiagnostic("TASK", before, after, change, 97); // Writer must report the outer task UID.
        child.setNotes("changed");
        assertDiagnostic("TASK", before, after, change, 80);
        child.setNotes("One\nTwo");
        child.setBaselineFinish(FINISH);
        assertDiagnostic("TASK", before, after, change, 80);
        child.setBaselineFinish(null);
        add(root.addTask(), 115, 1, "Extra row");
        assertDiagnostic("TASK", before, after, change, 80);
    }

    @Test void editMatchesByUidAndAllowsOnlySpecifiedFields() throws Exception {
        ProjectFile before = project(), after = renamed();
        Task task = after.getTaskByUniqueID(12);
        task.setID(1234);
        after.getTaskByUniqueID(11).setID(12);
        verify(before, after, RENAME, 12);
        assertThrows(IOException.class, () -> verify(before, after, RENAME, 11));
        task.setCritical(!task.getCritical());
        assertThrows(IOException.class, () -> verify(before, after, RENAME, 12));
        task.setCritical(!task.getCritical());
        task.setFinish(FINISH.withHour(16));
        assertThrows(IOException.class, () -> verify(before, after, RENAME, 12));
    }

    @Test void dateAndProgressEditAllowsOnlyTargetAndAncestorSchedulingEffects() throws Exception {
        ProjectFile before = project(), after = project();
        Task task = after.getTaskByUniqueID(12);
        String change = """
            {"operation":"edit","uid":12,"finish":"2026-11-09","progress":60,"notes":""}
            """;
        task.setFinish(FINISH.plusDays(3).withHour(16));
        task.setDuration(Duration.getInstance(4, org.mpxj.TimeUnit.DAYS));
        task.setWork(Duration.getInstance(32, HOURS));
        task.setPercentageComplete(60.0);
        task.setActualStart(START);
        task.setActualDuration(Duration.getInstance(19.2, HOURS));
        task.setNotes(null);
        var assignment = task.getResourceAssignments().get(0);
        assignment.setFinish(task.getFinish());
        assignment.setWork(task.getWork());
        assignment.setActualWork(Duration.getInstance(19.2, HOURS));
        after.getResourceByUniqueID(21).setWork(task.getWork());
        after.getTaskByUniqueID(10).setFinish(task.getFinish());
        after.getTaskByUniqueID(10).setPercentageComplete(32);
        after.getTaskByUniqueID(0).setFinish(task.getFinish());
        verify(before, after, change, 12);
        assignment.setUnits(25);
        assertThrows(IOException.class, () -> verify(before, after, change, 12));
        assignment.setUnits(100);
        after.getTaskByUniqueID(11).setStart(START.minusHours(1));
        assertThrows(IOException.class, () -> verify(before, after, change, 12));
    }

    @Test void summaryAllowsNameAndNotesButNotSchedulingOrDeletion() throws Exception {
        ProjectFile before = project(), after = project();
        Task summary = after.getTaskByUniqueID(10);
        summary.setName("Renamed summary");
        summary.setNotes("More");
        verify(before, after, """
            {"operation":"edit","uid":10,"name":"Renamed summary","notes":"More"}
            """, 10);
        assertThrows(IOException.class, () -> verify(before, after, """
            {"operation":"edit","uid":10,"progress":0}
            """, 10));
        after.removeTask(summary);
        assertThrows(IOException.class, () -> verify(before, after, """
            {"operation":"delete","uid":10}
            """, 10));
    }

    @Test void deleteAllowsIncomingLinkAndAssignmentRemovalButRejectsAnySuccessor() throws Exception {
        ProjectFile before = project(), after = project();
        removeTarget(after);
        after.getTaskByUniqueID(40).setID(12);
        after.getTaskByUniqueID(10).setWork(Duration.getInstance(8, HOURS));
        verify(before, after, DELETE, 12);
        assertThrows(IOException.class, () -> verify(before, after, DELETE, 11));
        after.getRelations().clear();
        assertThrows(IOException.class, () -> verify(before, after, DELETE, 12));
        link(after, 11, 40, Duration.getInstance(8, HOURS));
        link(before, 12, 40, Duration.getInstance(1, HOURS)); // Successor isn't visible in JSON.
        assertThrows(IOException.class, () -> verify(before, after, DELETE, 12));
    }

    @Test void detectsCollateralLossesOutsideTheVisibleTaskList() throws Exception {
        reject(after -> after.removeTask(after.getTaskByUniqueID(40)));
        reject(after -> after.getTaskByUniqueID(40).setNotes("Hidden changed"));
        reject(after -> after.getTaskByUniqueID(40).setBaselineStart(START.plusDays(1)));
        reject(after -> Collections.swap(after.getTaskByUniqueID(0).getChildTasks(), 0, 1));
        reject(after -> after.getTaskByUniqueID(10).addChildTask(after.getTaskByUniqueID(40)));
        reject(after -> after.getProjectProperties().setMppFileType(9));
        reject(after -> after.getProjectProperties().setBaselineDate(FINISH));
        reject(after -> after.addIgnoredError(new IOException("partial parse")));
    }

    @Test void detectsResourceAssignmentDependencyAndCalendarChanges() throws Exception {
        reject(after -> after.getResourceByUniqueID(21).setName("Same UID, renamed resource"));
        reject(after -> after.getResourceByUniqueID(21).getAvailability().add(new org.mpxj.Availability(START, FINISH, 125)));
        reject(after -> after.getResourceAssignments().getByUniqueID(55).setUniqueID(56));
        reject(after -> after.getResourceAssignments().getByUniqueID(55).setResourceUniqueID(null));
        reject(after -> after.getResourceAssignments().getByUniqueID(55).setWork(Duration.getInstance(2, HOURS)));
        reject(after -> after.getResourceAssignments().getByUniqueID(55).setBaselineCost(15));
        reject(after -> after.getProjectProperties().setDefaultCalendarUniqueID(null));
        reject(after -> after.getDefaultCalendar().setWorkingDay(DayOfWeek.MONDAY, false));
        reject(after -> after.getDefaultCalendar().getCalendarHours(DayOfWeek.MONDAY).clear());
        reject(after -> after.getDefaultCalendar().getCalendarExceptions().get(0).add(
            new LocalTimeRange(LocalTime.of(9, 0), LocalTime.of(11, 0))));
        reject(after -> after.getDefaultCalendar().getWorkWeeks().get(0).setWorkingDay(DayOfWeek.MONDAY, false));
        reject(after -> replaceHiddenLink(after, Duration.getInstance(1, HOURS)));
        reject(after -> replaceHiddenLink(after, Duration.getInstance(8, org.mpxj.TimeUnit.ELAPSED_HOURS)));
        reject(after -> replaceHiddenLink(after, Duration.getInstance(8, org.mpxj.TimeUnit.PERCENT)));
        ProjectFile after = renamed();
        replaceHiddenLink(after, Duration.getInstance(1, org.mpxj.TimeUnit.DAYS)); // 8 working hours.
        verify(project(), after, RENAME, 12);
    }

    @Test void allowsOnlyThePresenceOrAbsenceOfAnUnusedInheritedPlaceholderCalendar() throws Exception {
        ProjectFile before = project(), after = renamed();
        var inherited = addPlaceholderCalendar(before);
        placeholderResource(after);
        verify(before, after, RENAME, 12);

        before.getResourceByUniqueID(0).setCalendar(null);
        before.removeCalendar(inherited);
        addPlaceholderCalendar(after);
        verify(before, after, RENAME, 12);
        after.getResourceByUniqueID(0).setNotes("private changed notes");
        assertDiagnostic("RESOURCE", before, after);
    }

    @Test void rejectsLosingAnyCalendarThatIsCustomOrInUse() throws Exception {
        for (Consumer<ProjectCalendar> customize : List.<Consumer<ProjectCalendar>>of(
            c -> c.setWorkingDay(DayOfWeek.SATURDAY, false),
            c -> c.addCalendarHours(DayOfWeek.MONDAY).add(new LocalTimeRange(LocalTime.of(9, 0), LocalTime.of(17, 0))),
            c -> c.addCalendarException(START.toLocalDate()), c -> c.addWorkWeek(),
            c -> c.setCalendarMinutesPerDay(420), c -> c.setPersonal(false), c -> c.setType(CalendarType.PROJECT),
            c -> c.setParent(null)
        )) {
            ProjectFile before = project(), after = renamed();
            customize.accept(addPlaceholderCalendar(before));
            placeholderResource(after);
            assertDiagnostic("CALENDAR", before, after);
        }

        ProjectFile before = project(), after = renamed();
        var calendar = addPlaceholderCalendar(before);
        placeholderResource(after);
        before.getResourceByUniqueID(21).setCalendar(calendar);
        assertDiagnostic("CALENDAR", before, after);
        before.getResourceByUniqueID(21).setCalendar(before.getDefaultCalendar());
        before.getTaskByUniqueID(40).setCalendar(calendar);
        after.getTaskByUniqueID(40).setCalendarUniqueID(calendar.getUniqueID()); // Dangling reference on staged side.
        assertDiagnostic("CALENDAR", before, after);
        before.getTaskByUniqueID(40).setCalendar(null);
        after.getTaskByUniqueID(40).setCalendar(null);
        var child = before.addCalendar();
        var stagedChild = after.addCalendar();
        child.setParent(calendar);
        stagedChild.setUniqueID(child.getUniqueID());
        stagedChild.setParent(calendar); // Even a parent reference on the side missing it must block the exception.
        assertDiagnostic("CALENDAR", before, after);
        before.removeCalendar(child);
        after.removeCalendar(stagedChild);
        before.getResourceAssignments().getByUniqueID(55).setResourceUniqueID(0);
        assertDiagnostic("CALENDAR", before, after);
    }

    @Test void preservesPresentCalendarIdsRulesAndBaselineSelection() throws Exception {
        ProjectFile before = project(), after = renamed();
        var a = addPlaceholderCalendar(before);
        var b = addPlaceholderCalendar(after);
        verify(before, after, RENAME, 12);
        b.setWorkingDay(DayOfWeek.MONDAY, false);
        assertDiagnostic("CALENDAR", before, after);
        b.setCalendarDayType(DayOfWeek.MONDAY, org.mpxj.DayType.DEFAULT);
        b.setUniqueID(1001);
        after.getResourceByUniqueID(0).setCalendar(b);
        assertDiagnostic("CALENDAR", before, after);
        after.getResourceByUniqueID(0).setCalendar(null);
        after.removeCalendar(b);
        before.getProjectProperties().setBaselineCalendarName(a.getName());
        after.getProjectProperties().setBaselineCalendarName(a.getName());
        assertDiagnostic("CALENDAR", before, after); // Same name but staged now resolves to project default.
    }

    @Test void independentlyScheduledFieldsOfManualTasksMustSurviveEvenIfTheyMatchEffectiveFields() throws Exception {
        ProjectFile before = project(), after = renamed();
        Task a = before.getTaskByUniqueID(12), b = after.getTaskByUniqueID(12);
        for (Task task : List.of(a, b)) {
            task.setTaskMode(TaskMode.MANUALLY_SCHEDULED);
            task.setScheduledStart(task.getStart());
            task.setScheduledFinish(task.getFinish());
            task.setScheduledDuration(task.getDuration());
        }
        verify(before, after, RENAME, 12);
        b.setScheduledDuration(null);
        assertDiagnostic("TASK", before, after);
        b.setScheduledStart(null);
        b.setScheduledFinish(null);
        b.setScheduledDuration(Duration.getInstance(0, HOURS));
        assertDiagnostic("TASK", before, after);
        a.setScheduledStart(START.plusHours(1));
        assertDiagnostic("TASK", before, after);
    }

    @Test void manualDateAndProgressEditsLeaveTheIndependentScheduleIntact() throws Exception {
        ProjectFile before = project(), after = project();
        Task a = before.getTaskByUniqueID(12), b = after.getTaskByUniqueID(12);
        for (Task task : List.of(a, b)) {
            task.setTaskMode(TaskMode.MANUALLY_SCHEDULED);
            task.setScheduledStart(START.minusHours(1));
            task.setScheduledFinish(FINISH.plusHours(1));
            task.setScheduledDuration(Duration.getInstance(24, HOURS));
        }
        b.setScheduledDuration(Duration.getInstance(3, org.mpxj.TimeUnit.DAYS));
        b.setFinish(FINISH.plusDays(3));
        b.setDuration(Duration.getInstance(32, HOURS));
        String date = """
            {"operation":"edit","uid":12,"finish":"2026-11-09"}
            """;
        verify(before, after, date, 12);
        b.setScheduledStart(START);
        assertThrows(IOException.class, () -> verify(before, after, date, 12));
        b.setScheduledStart(a.getScheduledStart());
        b.setScheduledFinish(b.getFinish());
        assertThrows(IOException.class, () -> verify(before, after, date, 12));
        b.setScheduledFinish(a.getScheduledFinish());
        b.setScheduledDuration(b.getDuration());
        assertThrows(IOException.class, () -> verify(before, after, date, 12));

        b.setFinish(FINISH);
        b.setPercentageComplete(25);
        String progress = """
            {"operation":"edit","uid":12,"progress":25}
            """;
        assertThrows(IOException.class, () -> verify(before, after, progress, 12));
        b.setScheduledDuration(a.getScheduledDuration());
        verify(before, after, progress, 12);
    }

    @Test void preservesAssignmentResumeAndStopExceptForAllowedSchedulingEffects() throws Exception {
        ProjectFile before = project(), after = renamed();
        var a = before.getResourceAssignments().getByUniqueID(55);
        var b = after.getResourceAssignments().getByUniqueID(55);
        a.setResume(START.plusDays(1));
        b.setResume(a.getResume());
        a.setStop(START.plusHours(2));
        b.setStop(a.getStop());
        verify(before, after, RENAME, 12);
        b.setStop(null);
        assertDiagnostic("ASSIGNMENT", before, after);
        b.setStop(a.getStop());
        b.setResume(a.getResume().minusMinutes(1));
        assertDiagnostic("ASSIGNMENT", before, after);

        after.getTaskByUniqueID(12).setPercentageComplete(25);
        verify(before, after, """
            {"operation":"edit","uid":12,"name":"Ship revised","progress":25}
            """, 12);
        after.getTaskByUniqueID(11).setPercentageComplete(25);
        after.getTaskByUniqueID(12).setPercentageComplete(0);
        after.getTaskByUniqueID(12).setName("Ship");
        IOException error = assertThrows(IOException.class, () -> verify(before, after, """
            {"operation":"edit","uid":11,"progress":25}
            """, 11));
        assertEquals("MPP_WRITE_VERIFY_ASSIGNMENT", MppReadbackGuard.diagnostic(error));
    }

    @Test void toleratesOnlyAdjacentFiniteValuesOnKnownMonetaryTotals() throws Exception {
        ProjectFile before = project(), after = renamed();
        var a = before.getResourceAssignments().getByUniqueID(55);
        var b = after.getResourceAssignments().getByUniqueID(55);
        a.setCost(1200.0000000000002);
        b.setCost(1200.0);
        a.setRemainingCost(1200.0000000000002);
        b.setRemainingCost(1200.0);
        var original = before.getResourceByUniqueID(21);
        var staged = after.getResourceByUniqueID(21);
        original.setCost(2400.0000000000005);
        staged.setCost(2400.0);
        original.setRemainingCost(1200.0);
        staged.setRemainingCost(1200.0000000000002);
        verify(before, after, RENAME, 12);

        b.setCost(1200.01);
        assertDiagnostic("ASSIGNMENT", before, after);
        a.setCost(1e15);
        b.setCost(Math.nextUp(1e15));
        assertDiagnostic("ASSIGNMENT", before, after); // Adjacent here is more than a cent.
        a.setCost(1200.0);
        b.setCost(1200.0);
        b.setRemainingCost(1200.01);
        assertDiagnostic("ASSIGNMENT", before, after);
        a.setRemainingCost(null);
        b.setRemainingCost(Double.MIN_VALUE);
        assertDiagnostic("ASSIGNMENT", before, after);
        a.setRemainingCost(Double.MAX_VALUE);
        b.setRemainingCost(Double.POSITIVE_INFINITY);
        assertDiagnostic("ASSIGNMENT", before, after);
        b.setRemainingCost(Double.MAX_VALUE);
        staged.setRemainingCost(Math.nextUp(Math.nextUp(1200.0)));
        assertDiagnostic("RESOURCE", before, after);
        staged.setRemainingCost(1200.0);
        original.setCost(1024.0);
        staged.setCost(Math.nextDown(Math.nextDown(1024.0)));
        assertDiagnostic("RESOURCE", before, after); // Two steps even though the difference is one ULP at 1024.
        staged.setCost(Math.nextDown(1024.0));
        verify(before, after, RENAME, 12);

        b.setActualCost(Math.nextUp(1200.0));
        a.setActualCost(1200.0);
        assertDiagnostic("ASSIGNMENT", before, after);
        b.setActualCost(1200.0);
        b.setUnits(Math.nextUp(100.0));
        assertDiagnostic("ASSIGNMENT", before, after);
        b.setUnits(100.0);
        staged.setActualCost(Math.nextUp(100.0));
        original.setActualCost(100.0);
        assertDiagnostic("RESOURCE", before, after);
    }

    @Test void rejectsMalformedChangeRequests() {
        for (String invalid : new String[] {
            "{}", "[]", "{\"operation\":\"edit\",\"uid\":12}", "{\"operation\":\"delete\",\"uid\":12,\"notes\":\"\"}",
            RENAME.replace(":12", ":0"), RENAME.replace("\"name\"", "\"id\""), RENAME.replace("Ship revised", " "),
            ADD.replace("11-04", "02-30"), ADD.replace("11-04", "11-04T08:00"), ADD.replace("2026", "0000"),
            ADD.replace(":25", ":25.0"), ADD.replace(":25", ":101"), ADD.replace("11-04", "11-07"),
        }) {
            assertThrows(IOException.class, () -> MppReadbackGuard.Change.parse(JSON.readTree(invalid)), invalid);
        }
    }

    @Test void parsesNestedAddOptionsAndAcceptsRelationshipOnlyEdits() throws Exception {
        String child = """
            {"operation":"add","kind":"ordinary","name":"Child","start":"2026-11-04","finish":"2026-11-06",
             "progress":0,"resources":[{"uid":21}],"predecessors":[{"uid":11}]}
            """;
        var request = MppReadbackGuard.Change.parse(JSON.readTree("""
            {"operation":"add","kind":"summary","name":"Heading","parentUid":0,"child":%s}
            """.formatted(child.strip())));
        assertTrue(request.options().isSummary());
        assertFalse(request.schedule());
        assertEquals(21, request.child().options().resources().get(0).uid());
        assertEquals(11, request.child().options().predecessors().get(0).uid());
        var edit = MppReadbackGuard.Change.parse(JSON.readTree("""
            {"operation":"edit","uid":12,"predecessors":[]}
            """));
        assertEquals(List.of(), edit.options().predecessors());
        assertNull(edit.options().parentUid());
    }

    @Test void rejectsMalformedStructuralChangeRequests() {
        String summary = """
            {"operation":"add","kind":"summary","name":"Heading","childUid":12}
            """;
        for (String invalid : List.of(
            summary.replace(",\"childUid\":12", ""), summary.replace("\"childUid\":12", "\"childUid\":0"),
            summary.replace("\"childUid\":12", "\"childUid\":12,\"parentUid\":10"),
            summary.replace("\"childUid\":12", "\"childUid\":12,\"progress\":0"),
            summary.replace("\"childUid\":12", "\"childUid\":12,\"start\":\"2026-11-04\""),
            summary.replace("\"childUid\":12", "\"childUid\":12,\"child\":" + ADD.strip()),
            summary.replace("\"childUid\":12", "\"child\":" + RENAME),
            summary.replace("\"childUid\":12", "\"child\":" + summary.strip()),
            summary.replace("\"childUid\":12", "\"child\":" + ADD.replace("\"operation\":\"add\"", "\"operation\":\"add\",\"parentUid\":0").strip()),
            summary.replace("\"childUid\":12", "\"child\":" + ADD.replace("\"progress\":25,", "").strip()),
            "{\"operation\":\"edit\",\"uid\":12,\"parentUid\":-1}",
            "{\"operation\":\"delete\",\"uid\":12,\"parentUid\":0}"
        )) {
            assertThrows(IOException.class, () -> MppReadbackGuard.Change.parse(JSON.readTree(invalid)), invalid);
        }
    }

    @Test void readsRealUnchangedFixturesAndEmitsOnlyNewJson() throws Exception {
        for (String name : new String[] {"baseline.mpp", "resources.mpp", "project2000.mpp"}) {
            Path original = FIXTURES.resolve(name), staged = Files.copy(original, temp.resolve("copy-" + name));
            byte[] bytes = Files.readAllBytes(original);
            ProjectFile project = MppParser.readProject(staged);
            Task task = project.getTasks().stream().filter(t -> t.getUniqueID() > 0 && t.getName() != null).findFirst().orElseThrow();
            var change = JSON.createObjectNode().put("operation", "edit").put("uid", task.getUniqueID()).put("name", task.getName());
            Path request = Files.writeString(temp.resolve(name + ".change"), change.toString());
            Path output = temp.resolve(name + ".json");
            int uid = task.getUniqueID();
            assertThrows(IOException.class, () -> MppReadbackGuard.verify(original, staged, request, uid, staged));
            MppReadbackGuard.verify(original, staged, request, uid, output);
            assertEquals(JSON.valueToTree(MppParser.projectJson(project)), JSON.readTree(output.toFile()));
            change.put("name", "not in fixture");
            Files.writeString(request, change.toString());
            assertThrows(IOException.class, () -> MppReadbackGuard.verify(original, staged, request, uid, temp.resolve("incorrect.json")));
            assertFalse(Files.exists(temp.resolve("incorrect.json")));
            assertArrayEquals(bytes, Files.readAllBytes(original));
            assertArrayEquals(bytes, Files.readAllBytes(staged));
        }
    }

    @Test void cliRejectsCorruptReadbackAndOversizeRequestWithSanitizedDiagnostics() throws Exception {
        Path original = FIXTURES.resolve("resources.mpp");
        Path staged = Files.writeString(temp.resolve("private-staged.mpp"), "private data");
        Path request = Files.writeString(temp.resolve("private-change.json"), RENAME);
        Path output = temp.resolve("project.json");
        assertCliFailure(3, "MPP_WRITE_VERIFY_READ", original, staged, request, output);
        assertCliFailure(3, "MPP_WRITE_VERIFY", staged, original, request, output);
        Files.writeString(request, "\"private malformed request\"");
        assertCliFailure(3, "MPP_WRITE_VERIFY", original, staged, request, output);
        Files.writeString(request, " ".repeat(1024 * 1024 + 1));
        assertCliFailure(4, "MPP_RESOURCE_LIMIT", original, staged, request, output);
        assertEquals("private data", Files.readString(staged));
    }

    @Test void cliPrintsOnlyTheKnownGroupForMismatches() throws Exception {
        Path original = FIXTURES.resolve("project2019.mpp");
        Path request = Files.writeString(temp.resolve("private-change.json"), RENAME);
        Path output = temp.resolve("project.json");
        assertCliFailure(3, "MPP_WRITE_VERIFY_TASK", original, original, request, output);
        assertCliFailure(3, "MPP_WRITE_VERIFY_PROJECT", original, FIXTURES.resolve("project2000.mpp"), request, output);
        assertEquals("MPP_WRITE_VERIFY", MppReadbackGuard.diagnostic(new IOException("MPP_WRITE_VERIFY_PRIVATE")));
    }

    @Test void verifiesDependencyAndIncompleteStagedReadCategories() throws Exception {
        ProjectFile before = project(), after = renamed();
        replaceHiddenLink(after, Duration.getInstance(1, HOURS));
        assertDiagnostic("DEPENDENCY", before, after);
        after.addIgnoredError(new IOException("private incomplete parse"));
        assertDiagnostic("READ", before, after);
    }

    private static void assertDiagnostic(String group, ProjectFile before, ProjectFile after) {
        assertDiagnostic(group, before, after, RENAME, 12);
    }

    private static void assertDiagnostic(String group, ProjectFile before, ProjectFile after, String change, int uid) {
        IOException error = assertThrows(IOException.class, () -> verify(before, after, change, uid));
        assertEquals("MPP_WRITE_VERIFY_" + group, MppReadbackGuard.diagnostic(error));
    }

    private static void assertCliFailure(int code, String diagnostic, Path original, Path staged, Path request, Path output)
            throws Exception {
        String command = Path.of(System.getProperty("java.home"), "bin", "java").toString();
        String classpath = System.getProperty("surefire.test.class.path", System.getProperty("java.class.path"));
        Process process = new ProcessBuilder(command, "-cp", classpath, MppReadbackGuard.class.getName(),
            original.toString(), staged.toString(), request.toString(), "12", output.toString())
            .redirectErrorStream(true).start();
        try {
            assertTrue(process.waitFor(20, TimeUnit.SECONDS), "readback subprocess timeout");
            assertEquals(code, process.exitValue());
            assertEquals(diagnostic, new String(process.getInputStream().readAllBytes(), StandardCharsets.UTF_8).strip());
            assertFalse(Files.exists(output));
        } finally {
            process.destroyForcibly();
        }
    }

    private static void reject(Consumer<ProjectFile> mutate) throws Exception {
        ProjectFile before = project(), after = renamed();
        mutate.accept(after);
        assertThrows(IOException.class, () -> verify(before, after, RENAME, 12));
    }

    private static ProjectFile renamed() {
        ProjectFile after = project();
        after.getTaskByUniqueID(12).setName("Ship revised");
        return after;
    }

    private static void verify(ProjectFile before, ProjectFile after, String json, int uid) throws Exception {
        MppReadbackGuard.verify(before, after, MppReadbackGuard.Change.parse(JSON.readTree(json)), uid);
    }

    private static ProjectFile project() {
        ProjectFile project = new ProjectFile();
        project.getProjectProperties().setMppFileType(14);
        var calendar = project.addDefaultBaseCalendar();
        project.setDefaultCalendar(calendar);
        calendar.addCalendarException(LocalDate.of(2026, 12, 25)).setName("Holiday");
        var week = calendar.addWorkWeek();
        week.setDateRange(new LocalDateRange(LocalDate.of(2026, 12, 7), LocalDate.of(2026, 12, 11)));
        week.setWorkingDay(DayOfWeek.MONDAY, true);
        var resource = project.addResource();
        resource.setUniqueID(21);
        resource.setName("Alex");
        resource.setCalendar(calendar);
        Task root = add(project.addTask(), 0, 0, "Project summary");
        root.setID(0);
        Task summary = add(root.addTask(), 10, 1, "Release");
        add(summary.addTask(), 11, 2, "Build");
        Task target = add(summary.addTask(), 12, 2, "Ship");
        target.setNotes("old notes");
        target.setBaselineStart(START);
        target.setBaselineFinish(FINISH);
        var assignment = target.addResourceAssignment(resource);
        assignment.setUniqueID(55);
        assignment.setUnits(100);
        assignment.setWork(Duration.getInstance(24, HOURS));
        assignment.setBaselineWork(Duration.getInstance(24, HOURS));
        var hidden = root.addTask();
        hidden.setUniqueID(40);
        hidden.setOutlineLevel(1);
        hidden.setName("Undated");
        hidden.setBaselineStart(START);
        link(project, 11, 12, Duration.getInstance(0, HOURS));
        link(project, 11, 40, Duration.getInstance(8, HOURS));
        return project;
    }

    private static ProjectFile nestedProject() {
        ProjectFile project = project();
        Task root = project.getTaskByUniqueID(0);
        move(project.getTaskByUniqueID(11), root);
        Task outer = add(root.addTask(), 50, 1, "Second release");
        Task destination = add(outer.addTask(), 51, 2, "New team");
        add(destination.addTask(), 52, 3, "Prepare");
        return project;
    }

    private static void move(Task task, Task parent) {
        Task oldParent = task.getParentTask();
        var roots = task.getParentFile().getChildTasks();
        if (oldParent == null) roots.remove(task);
        else oldParent.removeChildTask(task);
        if (parent == null) {
            roots.add(task);
            task.setOutlineLevel(1);
        } else {
            parent.addChildTask(task);
            task.setOutlineLevel(parent.getOutlineLevel() + 1);
        }
    }

    private static Resource placeholderResource(ProjectFile project) {
        Resource resource = project.addResource();
        resource.setUniqueID(0);
        resource.setID(0);
        resource.setType(ResourceType.WORK);
        resource.setActive(true);
        return resource;
    }

    private static ProjectCalendar addPlaceholderCalendar(ProjectFile project) {
        ProjectCalendar calendar = project.addCalendar();
        calendar.setName("Unnamed Resource");
        calendar.setParent(project.getDefaultCalendar());
        calendar.setType(CalendarType.RESOURCE);
        calendar.setPersonal(true);
        Resource owner = project.getResourceByUniqueID(0);
        if (owner == null) owner = placeholderResource(project);
        owner.setCalendar(calendar);
        return calendar;
    }

    private static Task add(Task task, int uid, int outlineLevel, String name) {
        task.setUniqueID(uid);
        task.setOutlineLevel(outlineLevel);
        task.setName(name);
        task.setActive(true);
        task.setStart(START);
        task.setFinish(FINISH);
        task.setDuration(Duration.getInstance(24, HOURS));
        task.setWork(Duration.getInstance(24, HOURS));
        return task;
    }

    private static void link(ProjectFile project, int from, int to, Duration lag) {
        project.getTaskByUniqueID(to).addPredecessor(new Relation.Builder()
            .predecessorTask(project.getTaskByUniqueID(from)).type(RelationType.FINISH_START).lag(lag));
    }

    private static void removeTarget(ProjectFile project) {
        project.getRelations().removeIf(relation -> relation.getSuccessorTask().getUniqueID() == 12);
        project.removeTask(project.getTaskByUniqueID(12));
    }

    @Test void rejectsLostColorsOnUneditedTasks() throws Exception {
        ProjectFile before = MppParser.readProject(FIXTURES.resolve("project2019.mpp"));
        ProjectFile after = MppParser.readProject(FIXTURES.resolve("project2019.mpp"));
        Task target = after.getTasks().stream()
                .filter(t -> t.getUniqueID() != null && t.getUniqueID() > 0 && !t.getSummary())
                .findFirst().orElseThrow();
        Task other = after.getTasks().stream()
                .filter(t -> t.getUniqueID() != null && t.getUniqueID() > 0 && !t.getUniqueID().equals(target.getUniqueID()))
                .findFirst().orElseThrow();
        int targetUid = target.getUniqueID();
        int otherUid = other.getUniqueID();
        String rename = "{\"operation\":\"edit\",\"uid\":" + targetUid + ",\"name\":\"Renamed\"}";
        target.setName("Renamed");

        var fg = new java.awt.Color(0xDC, 0x26, 0x26);
        var bg = new java.awt.Color(0xFE, 0xF3, 0xC7);
        var style = new org.mpxj.mpp.TableFontStyle(
                otherUid, null, null, false, false, false, false,
                fg, bg, org.mpxj.mpp.BackgroundPattern.SOLID,
                false, false, false, false, true, true, true, false);
        setGanttTableFontStyles(before, new org.mpxj.mpp.TableFontStyle[]{style});
        setGanttTableFontStyles(after, new org.mpxj.mpp.TableFontStyle[]{style});
        verify(before, after, rename, targetUid);

        var droppedBg = new org.mpxj.mpp.TableFontStyle(
                otherUid, null, null, false, false, false, false,
                fg, null, org.mpxj.mpp.BackgroundPattern.TRANSPARENT,
                false, false, false, false, true, false, true, false);
        setGanttTableFontStyles(after, new org.mpxj.mpp.TableFontStyle[]{droppedBg});
        assertDiagnostic("TASK", before, after, rename, targetUid);

        setGanttTableFontStyles(after, new org.mpxj.mpp.TableFontStyle[0]);
        assertDiagnostic("TASK", before, after, rename, targetUid);
    }

    private static void setGanttTableFontStyles(ProjectFile project, org.mpxj.mpp.TableFontStyle[] styles)
            throws ReflectiveOperationException {
        org.mpxj.mpp.GanttChartView gantt = null;
        for (org.mpxj.View view : project.getViews()) {
            if (view instanceof org.mpxj.mpp.GanttChartView candidate) {
                gantt = candidate;
                break;
            }
        }
        assertNotNull(gantt, "expected GanttChartView in fixture");
        var field = org.mpxj.mpp.GanttChartView.class.getDeclaredField("m_tableFontStyles");
        field.setAccessible(true);
        field.set(gantt, styles);
    }

    private static void replaceHiddenLink(ProjectFile project, Duration lag) {
        project.getRelations().removeIf(relation -> relation.getSuccessorTask().getUniqueID() == 40);
        link(project, 11, 40, lag);
    }
}
