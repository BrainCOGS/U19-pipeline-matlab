classdef TestSessionMissingRecords < matlab.unittest.TestCase
% Tests for no longer flagging sessions whose behavior file is missing, and for
% the one Slack alert that lists sessions still missing records after 3 days
% (find_sessions_missing_records, report_sessions_missing_records).
%
% Regression context: rig 185A-Rig1's behavior files reached cup on
% 2026-12-07, weeks after the sessions, because the nightly copy job had been
% failing. Meanwhile behavior.TowersSession and acquisition.SessionBlock could
% not open the files and, once a session was 3 days old, set is_bad_session=1,
% so the sessions were never ingested once the files arrived. An audit found
% 933 sessions flagged this way since 2025-06 and 215 more marked
% invalid_session=1 (by acquisition.Session's 3-day rule and by the copy job
% when the rig had no local file). Every one of those files loads.
%
% The reporting is tested with a stand-in for send_slack_notification_rich and
% a temporary state file, so these run without a database.

    properties
        StateFile
        T0 = datetime(2026, 12, 8, 10, 0, 0)
    end

    methods(TestMethodSetup)
        function use_temporary_state_file(testCase)
            testCase.StateFile = [tempname '.mat'];
            testCase.addTeardown(@() delete_if_exists(testCase.StateFile));
        end
    end

    methods(Static)
        function ok = record_call(calls, varargin)
        % Records the call and, like send_slack_notification_rich, returns
        % true for a message Slack accepted.
            calls(sprintf('call%d', calls.Count + 1)) = varargin;
            ok = true;
        end

        function value = option(args, name)
            idx = find(strcmp(args(1:end-1), name), 1);
            value = args{idx + 1};
        end

        function missing = must_not_check() %#ok<STOUT>
        % Stand-in for find_sessions_missing_records that must not be run.
            error('test:called', 'must not be checked again today');
        end

        function code = source(relative_path)
        % Source without full-line comments.
            code = strjoin(TestScheduledTaskScripts.read_lines(relative_path), newline);
            code = regexprep(code, '^\s*%[^\n]*', '', 'lineanchors');
        end

        function missing = example_missing()
            missing = struct( ...
                'subject_fullname', {'jk8386_jknpx11', 'jk8386_jknpx11', 'jk8386_jknpx13', 'efonseca_ef717'}, ...
                'session_date',     {'2026-12-03',     '2026-12-04',     '2026-12-04',     '2026-12-01'}, ...
                'session_number',   {0, 0, 0, 1}, ...
                'session_location', {'185A-Rig1',      '185A-Rig1',      '185A-Rig1',      '165A-miniVR-T-1'}, ...
                'missing_table',    {'behavior.TowersSession', 'behavior.TowersSession', ...
                                     'acquisition.Session', 'behavior.TowersBlock'}, ...
                'file_on_cup',      {false, false, true, true}, ...
                'is_finished',      {1, 1, 1, 0});
        end
    end

    methods
        function sent = report(testCase, missing, at, slack_fn)
            sent = report_sessions_missing_records(missing, ...
                'state_file', testCase.StateFile, 'slack_fn', slack_fn, ...
                'now', testCase.T0 + at);
        end

        function fn = recorder(~, calls)
            fn = @(varargin) TestSessionMissingRecords.record_call(calls, varargin{:});
        end
    end

    methods(Test)

        % ---- the regression: nothing flags a session for a missing file ----

        function testMissingFileDoesNotFlagSessions(testCase)
            files = {'schemas/+acquisition/Session.m', ...
                     'schemas/+acquisition/SessionBlock.m', ...
                     'schemas/+behavior/TowersSession.m', ...
                     'scripts/copy_behavior_files/copy_remote_behavior_files.m'};
            for i = 1:numel(files)
                code = TestSessionMissingRecords.source(files{i});
                if contains(files{i}, 'copy_remote_behavior_files')
                    % Only runs aborted before saving, in their own branch.
                    code = regexprep(code, 'if can_flag\s*\n.*?(?=elseif recent)', '');
                end
                testCase.verifyEmpty(regexp(code, ...
                    'update\s*\([^;\n]*''(is_bad_session|invalid_session)''', 'once'), ...
                    sprintf('%s still flags sessions whose file is missing', files{i}));
            end
        end

        function testOnlyAbortedRunsAreFlagged(testCase)
            % The copy job flags a session only when it is unfinished, was
            % never ingested, ran before yesterday, and has no file on the
            % rig or on cup while cup is reachable.
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_behavior_files/copy_remote_behavior_files.m');
            testCase.verifyNotEmpty(regexp(code, ['unfinished = ~isempty\(behavior_root\) && ' ...
                '~session_info\(i\)\.is_finished && \.\.\.\s*' ...
                '~ismember\(session_id\(session_info\(i\)\), ingested_ids\);\s*' ...
                'maybe_aborted = unfinished && session_date <= latest_aborted;'], 'once'));
            testCase.verifySubstring(code, 'latest_aborted = datetime(''today'') - days(2);');
            testCase.verifySubstring(code, 'ingested = fetch(to_copy & proj(acquisition.Session));');
            testCase.verifyNotEmpty(regexp(code, ['if isfile\(session_info\(i\)\.local_path_behavior_file\)' ...
                '.*?\n        continue\n    end'], 'once'), 'a file on the rig is never flagged');
            % The behavior folder on cup (where every behavior file goes, not
            % the rig's folder) is reachable and holds the session's path, so
            % an outage or another share isn't "no file".
            testCase.verifyNotEmpty(regexp(code, ['flaggable = unfinished && isempty\(reason\) && ' ...
                'is_under\(new_remote_file, behavior_root\) && \.\.\.\s*' ...
                'local_root_reachable\(session_info\(i\)\.local_path_behavior_file\);'], 'once'), ...
                'a session is flagged while the rig''s drive for its file is missing');
            testCase.verifySubstring(code, 'can_flag = flaggable && session_date <= latest_aborted;');
            testCase.verifyNotEmpty(regexp(code, ['if ~\(recent \|\| can_flag\)\s*continue\s*end\s*' ...
                'if ~isempty\(new_remote_file\) && isfile\(new_remote_file\)\s*continue\s*end\s*if can_flag'], ...
                'once'), 'cup is looked up for a session that can be neither listed nor flagged');
            testCase.verifyEqual(numel(regexp(code, 'update\(')), 1);
            testCase.verifyNotEmpty(regexp(code, ['\[~, local_path\] = lab\.utils\.get_path_from_official_dir\(' ...
                'custom\.BehaviorRootDataDir\);\s*if ~isempty\(local_path\) && isfolder\(local_path\)\s*' ...
                'root = local_path;'], 'once'));
            testCase.verifyEmpty(strfind(code, 'bucket_default_path'));
            % The log line naming them is collated like the missing files.
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_behavior_files/copy_behavior_files_script.m');
            testCase.verifySubstring(code, 'collate_messages(aborted_runs, 10, [], ''session(s)'')');
            % The alert lists any left, e.g. when a rig's copy job isn't running.
            code = TestSessionMissingRecords.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifyEmpty(strfind(code, 'is_aborted_run'));
        end

        % ---- report_sessions_missing_records ----

        function testNothingMissingSendsNothing(testCase)
            testCase.verifyFalse(testCase.report(struct([]), hours(0), ...
                @(varargin) error('test:called', 'must not be called')));
        end

        function testMissingSessionsAreSentInOneMessage(testCase)
            calls = containers.Map();
            testCase.verifyTrue(testCase.report( ...
                TestSessionMissingRecords.example_missing(), hours(0), testCase.recorder(calls)));
            testCase.verifyEqual(double(calls.Count), 1);
            args = calls('call1');
            testCase.verifyEqual(args{1}, 'automation_pipeline_error_notification');
            testCase.verifySubstring(TestSessionMissingRecords.option(args, 'text'), ...
                '4 session(s)');

            % One section per rig, the rig with the most sessions first.
            sections = TestSessionMissingRecords.option(args, 'sections');
            testCase.verifyNumElements(sections, 2);
            testCase.verifyEqual(sections{1}.title, ...
                '185A-Rig1: 3 session(s), 2026-12-03 to 2026-12-04');
            text = sections{1}.text;
            testCase.verifySubstring(text, 'behavior file not on cup: 2');
            testCase.verifySubstring(text, 'on cup but not ingested: 1');
            testCase.verifySubstring(text, 'jk8386_jknpx11 2026-12-03 #0: no behavior.TowersSession');
            testCase.verifySubstring(sections{2}.title, '165A-miniVR-T-1: 1 session(s)');
            testCase.verifySubstring(sections{2}.text, 'unfinished');
        end

        function testExamplesPerRigAreCapped(testCase)
            n = 12;
            missing = repmat(TestSessionMissingRecords.example_missing(), 1, 1);
            missing = repmat(missing(1), 1, n);
            for i = 1:n
                missing(i).session_date = sprintf('2026-11-%02d', i);
            end
            calls = containers.Map();
            testCase.report(missing, hours(0), testCase.recorder(calls));
            sections = TestSessionMissingRecords.option(calls('call1'), 'sections');
            testCase.verifySubstring(sections{1}.text, '... and 7 more');
            testCase.verifyEqual(numel(strfind(sections{1}.text, 'no behavior.TowersSession')), 5);
        end

        function testSameSessionsAreSentOncePerDay(testCase)
            calls = containers.Map();
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(testCase.report(missing, hours(0), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(missing, hours(1), testCase.recorder(calls)));
            % Sessions being ingested (fewer missing) is not news either.
            testCase.verifyFalse(testCase.report(missing(1:2), hours(2), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(missing, hours(25), testCase.recorder(calls)));
            testCase.verifyEqual(double(calls.Count), 2);
        end

        function testCheckIsNotRunAgainOnADayAlreadyReported(testCase)
            % populate_tables runs every hour; the check looks at cup for
            % each session, so it runs once a day while sessions are missing.
            calls = containers.Map();
            find_fn = @() TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(testCase.report(find_fn, hours(0), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report( ...
                @() error('test:called', 'must not be checked again today'), ...
                hours(5), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(find_fn, hours(24), testCase.recorder(calls)));
            testCase.verifyEqual(double(calls.Count), 2);
        end

        function testNightlyRunEndingEarlierStillSends(testCase)
            % The nightly populate ends at a different time each night: a run
            % 23.8 hours after the last alert, on the next day, sends it again.
            calls = containers.Map();
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(testCase.report(missing, hours(0), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(missing, hours(23.8), testCase.recorder(calls)));
        end

        function testSessionMovingToALaterTableIsNotNew(testCase)
            % Session X gains acquisition.Session but SessionBlock fails: it is
            % being ingested, not a new missing session.
            calls = containers.Map();
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(testCase.report(missing, hours(0), testCase.recorder(calls)));
            missing(3).missing_table = 'acquisition.SessionBlock';
            testCase.verifyFalse(testCase.report(missing, hours(1), testCase.recorder(calls)));
        end

        function testNewMissingSessionIsSentAtOnce(testCase)
            calls = containers.Map();
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(testCase.report(missing(1:3), hours(0), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(missing, hours(1), testCase.recorder(calls)));
        end

        function testCaughtUpIsAnnouncedOnce(testCase)
            calls = containers.Map();
            testCase.verifyTrue(testCase.report( ...
                TestSessionMissingRecords.example_missing(), hours(0), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(struct([]), hours(1), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(struct([]), hours(2), testCase.recorder(calls)));
            testCase.verifySubstring(TestSessionMissingRecords.option(calls('call2'), 'title'), ...
                'caught up');
        end

        function testSlackErrorIsAWarningAndSentNextRun(testCase)
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyWarning(@() testCase.report(missing, hours(0), ...
                @(varargin) error('test:slack', 'Slack is down')), ...
                'report_sessions_missing_records:SlackFailed');
            calls = containers.Map();
            testCase.verifyTrue(testCase.report(missing, hours(1), testCase.recorder(calls)));
        end

        function testMessageSlackDidNotAcceptIsSentNextRun(testCase)
            % send_slack_notification_rich doesn't throw when the webhook is
            % missing or Slack answers with an error: it warns and returns
            % false. That message must not count as sent.
            missing = TestSessionMissingRecords.example_missing();
            testCase.verifyWarning(@() testCase.report(missing, hours(0), ...
                @(varargin) false), 'report_sessions_missing_records:SlackFailed');
            calls = containers.Map();
            testCase.verifyTrue(testCase.report(missing, hours(1), testCase.recorder(calls)));

            % The same for the "caught up" message.
            testCase.verifyWarning(@() testCase.report(struct([]), hours(2), ...
                @(varargin) false), 'report_sessions_missing_records:SlackFailed');
            testCase.verifyTrue(testCase.report(struct([]), hours(3), testCase.recorder(calls)));
        end

        function testSlackSenderReportsWhetherItSent(testCase)
            code = TestSessionMissingRecords.source('utils/miscelaneous/send_slack_notification_rich.m');
            testCase.verifyNotEmpty(regexp(code, '^function ok = send_slack_notification_rich', ...
                'once', 'lineanchors'));
            testCase.verifyNotEmpty(regexp(code, 'webwrite\([^\n]*\n\s*ok = true;', 'once'), ...
                'ok must be set only after webwrite succeeds');
        end

        function testSlackSenderNeverThrows(testCase)
            % Bad arguments are a warning and false, as the callers expect.
            ok = testCase.verifyWarning(@() send_slack_notification_rich( ...
                'no_such_webhook', 'title', 5), 'SlackNotification:BuildFailed');
            testCase.verifyFalse(ok);
        end

        % ---- collate_messages: one message for many copy failures ----

        function testCollateMessagesListsEveryFailureUpToTheCap(testCase)
            lines = arrayfun(@(i) sprintf('file%d.mat: Access is denied', i), 1:12, ...
                'UniformOutput', false);
            msg = collate_messages(lines, 10);
            testCase.verifySubstring(msg, '12 failure(s)');
            testCase.verifySubstring(msg, 'file1.mat: Access is denied');
            testCase.verifySubstring(msg, 'file10.mat');
            testCase.verifyEmpty(strfind(msg, 'file11.mat'));
            testCase.verifySubstring(msg, '... and 2 more');
            testCase.verifyEqual(collate_messages({}, 10), '');
        end

        function testCollatedMessageFitsInASlackBlock(testCase)
            % Slack rejects a block over 3000 characters, and then the alert
            % is lost. 20 long copy failures (two video types, 10 each).
            path = ['C:\Data\' repmat('subdir\', 1, 40) 'video.avi'];
            lines = arrayfun(@(i) sprintf('pupillometry: %s%d: ERROR 5 Access is denied.', path, i), ...
                1:20, 'UniformOutput', false);
            msg = collate_messages(lines, 10);
            testCase.verifyLessThanOrEqual(numel(msg), 2000);
            testCase.verifySubstring(msg, '20 failure(s)');
            testCase.verifyNotEmpty(regexp(msg, '\.\.\. and \d+ more$', 'once'));
            testCase.verifyGreaterThanOrEqual(numel(strfind(msg, 'pupillometry: ')), 5);
        end

        % ---- wiring, checked at source level (needs a database to run) ----

        function testCopyJobsCollateTheirFailures(testCase)
            for f = {'scripts/copy_behavior_files/copy_remote_behavior_files.m', ...
                     'scripts/copy_video_files/copy_remote_video_files.m'}
                code = TestSessionMissingRecords.source(f{1});
                testCase.verifyNotEmpty(regexp(code, 'collate_messages\(', 'once'), ...
                    sprintf('%s reports only its last copy failure', f{1}));
            end
            % The video job sends one alert per run, not one per video type.
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_video_files/copy_video_files_script.m');
            testCase.verifyEqual(numel(regexp(code, 'notify_scheduled_task_failure\(')), 2, ...
                'copy_video_files_script should alert once for copy failures and once for an unhandled error');
            % Both types' failures are collated together, so the alert stays
            % within Slack's size limit.
            testCase.verifyNotEmpty(regexp(code, 'collate_messages\(copy_failures', 'once'));
            % An error copying one type doesn't drop the other type's failures.
            testCase.verifyNotEmpty(regexp(code, ...
                'try\s*\[final_status, ~, failures\] = copy_remote_video_files\(rig, video_type\{1\}\);\s*catch copy_err', ...
                'once'));
        end

        function testRetryDoesNotDependOnIsFinished(testCase)
            % The rig sets is_finished only after its own database insert
            % succeeds, so a saved session can be unfinished. Whether a session
            % is retried, copied or reported must not depend on it.
            code = TestSessionMissingRecords.source('schemas/+acquisition/Session.m');
            testCase.verifyNotEmpty(regexp(code, ['keySource = +acquisition\.SessionStarted & ' ...
                'struct\(''invalid_session'', 0\);'], 'once'));
            testCase.verifyEmpty(strfind(code, 'is_finished'));
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_behavior_files/copy_remote_behavior_files.m');
            testCase.verifyEmpty(regexp(code, 'fetch\([^;]*is_finished', 'once'), ...
                'the copy job leaves out files of unfinished sessions');
            % Missing files are listed for recent sessions only, finished or
            % not, so the copy job doesn't look for every one ever on cup.
            testCase.verifySubstring(code, 'recent = session_date >= oldest_checked;');
            testCase.verifyNotEmpty(regexp(code, ['elseif recent\s*missing_files\{end\+1\}'], 'once'), ...
                'the copy job looks for every missing file ever on cup each night');
        end

        function testCopyListDrains(testCase)
            % Bad sessions and other tasks' sessions never get a
            % TowersSession; they leave the copy job's list after 60 days
            % instead of being checked for ever.
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_behavior_files/copy_remote_behavior_files.m');
            testCase.verifyNotEmpty(regexp(code, ['never_towers = proj\(acquisition\.Session & ' ...
                '''\(is_bad_session = 1 OR task <> "Towers"\)'' & \.\.\.\s*' ...
                'sprintf\(''session_date < CURDATE\(\) - INTERVAL %d DAY'', RECENT_DAYS\)\);'], 'once'));
            testCase.verifySubstring(code, ['to_copy = (acquisition.SessionStarted - ' ...
                'behavior.TowersSession - never_towers) & key;']);
            testCase.verifySubstring(code, 'session_info = fetch(to_copy, ''*'');');
        end

        function testRetriedSessionsAreAlwaysReported(testCase)
            % Sessions are retried with no age limit, so the alert has none
            % either: nothing is retried with nobody told.
            code = TestSessionMissingRecords.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifySubstring(code, 'addParameter(p, ''max_age_days'', Inf');
            testCase.verifySubstring(code, 'if isfinite(opt.max_age_days)');
            testCase.verifySubstring(code, ...
                'started = acquisition.SessionStarted & window & ''invalid_session = 0'';');
        end

        function testEveryTaskIsIngestedAndReported(testCase)
            % AirPuffs and LinearTrack sessions were ingested into
            % acquisition.Session too, and its dependent tables need them.
            for f = {'schemas/+acquisition/Session.m', ...
                     'utils/miscelaneous/find_sessions_missing_records.m'}
                code = TestSessionMissingRecords.source(f{1});
                statement = regexp(code, '(keySource|started) = [^;]*;', 'match', 'once');
                testCase.verifyNotEmpty(statement, f{1});
                testCase.verifyEmpty(strfind(statement, 'task'), ...
                    sprintf('%s leaves out sessions of other tasks', f{1}));
            end
        end

        function testSessionKeepsItsTask(testCase)
            % Every session used to be stored as Towers; the task comes from
            % SessionStarted, which the Towers checks use too.
            code = TestSessionMissingRecords.source('schemas/+acquisition/Session.m');
            testCase.verifyNotEmpty(regexp(code, ...
                'started_task = fetch1\(acquisition\.SessionStarted & struct\(', 'once'));
            testCase.verifySubstring(code, 'key.task = started_task;');
            % A level the task doesn't have is a clear error (reported until
            % it is added), never a session stored as Towers.
            testCase.verifyNotEmpty(regexp(code, ['if ~exists\(task\.TaskLevelParameterSet & \.\.\.\s*' ...
                'struct\(''task'', started_task, ''level'', key\.level, ''set_id'', key\.set_id\)\)\s*' ...
                'error\(''acquisition:Session:TaskLevelMissing'''], 'once'));
            testCase.verifyEmpty(strfind(code, 'key.task = ''Towers'''));
            % The level is known before the task is chosen.
            testCase.verifyLessThan(strfind(code, '[key.session_performance, ~, key.level'), ...
                strfind(code, 'key.task = started_task;'));
            code = TestSessionMissingRecords.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifyNotEmpty(regexp(code, ['towers = acquisition\.Session & ' ...
                'proj\(started & struct\(''task'', ''Towers''\)\)'], 'once'));
        end

        function testThermalSessionReadsItsFile(testCase)
            % fetch1 with two attributes kept only the task.
            code = TestSessionMissingRecords.source('schemas/+thermal/ThermalSession.m');
            testCase.verifySubstring(code, ['data_dir = fetch(acquisition.SessionStarted & key, ' ...
                '''task'', ''new_remote_path_behavior_file'');']);
            testCase.verifyEmpty(regexp(code, 'fetch1\([^;]*''task'', ''new_remote_path_behavior_file''', 'once'));
        end

        function testCollatedMessagesCanNameWhatTheyList(testCase)
            msg = collate_messages({'a: /data/failure(s).mat'}, 10, [], 'session(s)');
            testCase.verifyTrue(startsWith(msg, sprintf('1 session(s):\n- a: /data/failure(s).mat')));
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_behavior_files/copy_behavior_files_script.m');
            testCase.verifySubstring(code, 'collate_messages(missing_files, 10, [], ''session(s)'')');
            testCase.verifyEmpty(strfind(code, 'strrep(collate_messages'));
        end

        function testFlaggedSessionsLeaveTheAlert(testCase)
            % The alert says to set invalid_session / is_bad_session by hand,
            % so every check must drop sessions flagged either way.
            code = TestSessionMissingRecords.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifyNotEmpty(regexp(code, ['towers = acquisition\.Session & proj\(started[^\n]*\.\.\.\s*' ...
                '''is_bad_session = 0'''], 'once'));
            testCase.verifyNotEmpty(regexp(code, ...
                'good_blocks = acquisition\.SessionBlock & ''is_bad_block = 0'' & proj\(towers\)', 'once'));
            testCase.verifySubstring(code, '''acquisition.Session'',      started - proj(acquisition.Session)');
            testCase.verifySubstring(code, '''acquisition.SessionBlock'', towers - proj(acquisition.SessionBlock)');
            testCase.verifySubstring(code, '''behavior.TowersSession'',   towers - proj(behavior.TowersSession)');
        end

        function testPartlyIngestedSessionsAreReported(testCase)
            % TowersBlock is compared block by block, so a session with only
            % some of its good blocks in TowersBlock is listed too.
            code = TestSessionMissingRecords.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifyNotEmpty(regexp(code, ['good_blocks = acquisition\.SessionBlock[^;]*' ...
                'proj\(behavior\.TowersSession\);'], 'once'));
            testCase.verifySubstring(code, ...
                '''behavior.TowersBlock'',     good_blocks - proj(behavior.TowersBlock)');
        end

        function testOneBadPathDoesNotStopTheCopy(testCase)
            % get_path_from_official_dir can throw on a malformed path; that
            % session is reported and the others are still copied.
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_behavior_files/copy_remote_behavior_files.m');
            testCase.verifyEqual(numel(regexp(code, 'get_path_from_official_dir\(')), 3);
            testCase.verifyEqual(numel(regexp(code, ...
                'try\s*\[~, new_remote_file\] = lab\.utils\.get_path_from_official_dir\(')), 2, ...
                'every path lookup in the copy loop must be inside a try');
            % So is the check that the behavior folder on cup is reachable.
            testCase.verifyNotEmpty(regexp(code, ['try\s*custom = lab\.utils\.get_dj_custom_variables\(\);\s*' ...
                '\[~, local_path\] = lab\.utils\.get_path_from_official_dir\('], 'once'));
        end

        function testSessionInsertErrorsAreReported(testCase)
            % Printed errors never reached populate_tables' report.
            code = TestSessionMissingRecords.source('schemas/+acquisition/Session.m');
            testCase.verifyEmpty(strfind(code, 'disp(err.message)'));
            testCase.verifyNotEmpty(regexp(code, ['insertSessionRowFromFile_Towers\(key, data\.log\);\s*' ...
                'catch err\s*throw\(addCause\(MException\(''acquisition:Session:InsertFailed'''], 'once'));
            % A file that isn't a behavior file says so in the report too.
            testCase.verifyNotEmpty(regexp(code, ...
                'error\(''acquisition:Session:NotABehaviorFile''', 'once'));
        end

        function testFollowUpFailuresDoNotBlockTheSession(testCase)
            % Water, manipulations, subtasks and video only warn, as before,
            % so a failure there doesn't roll back the session row.
            code = TestSessionMissingRecords.source('schemas/+acquisition/Session.m');
            testCase.verifyNotEmpty(regexp(code, ['insertSessionDetailsFromFile_Towers\(key, data\.log\);\s*' ...
                'catch err\s*warning\(''acquisition:Session:DetailsFailed'''], 'once'));
            % The rig's end-of-training insert still does both.
            testCase.verifyNotEmpty(regexp(code, ['function insertSessionFromFile_Towers\(self,key,log\)\s*' ...
                'self\.insertSessionRowFromFile_Towers\(key, log\);\s*' ...
                'self\.insertSessionDetailsFromFile_Towers\(key, log\);'], 'once'));
            % insert() must stay in the row step, and the water update in the details.
            row = regexp(code, 'function insertSessionRowFromFile_Towers.*?(?=function insertSessionDetailsFromFile_Towers)', ...
                'match', 'once');
            testCase.verifyNotEmpty(strfind(row, 'insert(acquisition.Session, key)'));
            testCase.verifyEmpty(strfind(row, 'updateWaterEarnedFromFile'));
        end

        function testSessionReadsOnlyTheLog(testCase)
            % A file without a log variable isn't loaded in full every run.
            code = TestSessionMissingRecords.source('schemas/+acquisition/Session.m');
            testCase.verifySubstring(code, 'lab.utils.read_behavior_file(key, [], true);');
            code = TestSessionMissingRecords.source('schemas/+lab/+utils/read_behavior_file.m');
            testCase.verifySubstring(code, 'if only_log || data_dir.task == "Towers"');
            testCase.verifySubstring(code, 'if nargin < 2 || (isnumeric(data_dir) && isempty(data_dir))');
        end

        function testMalformedStateIsIgnored(testCase)
            % A state file this version didn't write means sending again,
            % not an error from a report that never throws.
            for bad = {struct('foo', 1), struct('ids', {{}}), 'text', ...
                       struct('ids', {{'a'}}, 'sent_at', '2026-12-07')}
                state = bad{1}; %#ok<NASGU>
                save(testCase.StateFile, 'state');
                calls = containers.Map();
                sent = testCase.verifyWarning(@() testCase.report( ...
                    TestSessionMissingRecords.example_missing(), hours(0), ...
                    testCase.recorder(calls)), 'report_sessions_missing_records:StateUnreadable');
                testCase.verifyTrue(sent);
                testCase.verifyEqual(double(calls.Count), 1);
            end
        end

        function testAlertSaysAtLeastMinAge(testCase)
            % Sessions exactly min_age_days old are listed.
            calls = containers.Map();
            testCase.report(TestSessionMissingRecords.example_missing(), hours(0), ...
                testCase.recorder(calls));
            text = TestSessionMissingRecords.option(calls('call1'), 'text');
            testCase.verifySubstring(text, 'at least 3 days after they ran');
            code = TestSessionMissingRecords.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifySubstring(code, 'window = sprintf(''session_date <= "%s"''');
        end

        function testStateSurvivesReboots(testCase)
            code = TestSessionMissingRecords.source('utils/miscelaneous/report_sessions_missing_records.m');
            testCase.verifySubstring(code, 'fullfile(prefdir, ''u19_sessions_missing_records.mat'')');
        end

        function testUnreadableFileMessagesDoNotThrow(testCase)
            % Their own error replaced the real one (an undefined variable).
            code = TestSessionMissingRecords.source('schemas/+acquisition/Session.m');
            testCase.verifyEmpty(strfind(code, 'acqsession_file'));
            code = TestSessionMissingRecords.source('schemas/+lab/+utils/read_behavior_file.m');
            testCase.verifyNotEmpty(regexp(code, ...
                'filepath = data_dir\.new_remote_path_behavior_file;\s*end\s*try', 'once'), ...
                'filepath must be set before the try that prints it');
            % Tables that fetch data_dir as a struct print its path, as
            % concatenating the struct throws.
            for f = {'schemas/+thermal/ThermalSession.m', ...
                     'schemas/generic_manipulation/ManipulationSession.m', ...
                     'schemas/generic_subtask/SubtaskBlock.m', ...
                     'schemas/generic_subtask/SubtaskSession.m', ...
                     'schemas/+behavior_subtask/TwolickspoutsBlock.m', ...
                     'schemas/+behavior_subtask/TwolickspoutsSession.m'}
                code = TestSessionMissingRecords.source(f{1});
                testCase.verifyNotEmpty(regexp(code, ...
                    'data_dir = fetch\(acquisition\.SessionStarted & key, ''task'', ''new_remote_path_behavior_file''\);', ...
                    'once'), f{1});
                testCase.verifyEmpty(regexp(code, ', data_dir\]', 'once'), ...
                    sprintf('%s concatenates the data_dir struct', f{1}));
            end
        end

        function testIsUnderComparesWholeFolders(testCase)
            % The copy job's prefix test, run on its own: a sibling folder
            % whose name starts the same isn't inside.
            % The local function is copied to a temporary folder to call it.
            code = strjoin(TestScheduledTaskScripts.read_lines( ...
                'scripts/copy_behavior_files/copy_remote_behavior_files.m'), newline);
            body = regexp(code, 'function under = is_under\(.*?\nend\n', 'match', 'once');
            testCase.assertNotEmpty(body);
            folder = tempname;
            mkdir(folder);
            testCase.addTeardown(@() rmdir(folder, 's'));
            fid = fopen(fullfile(folder, 'is_under.m'), 'w');
            fwrite(fid, body);
            fclose(fid);
            addpath(folder);
            testCase.addTeardown(@() rmpath(folder));
            is_under = @(varargin) feval('is_under', varargin{:});
            testCase.verifyTrue(is_under('\\cup\braininit\Data\Raw\behavior\u\s\x.mat', ...
                '\\CUP\braininit\Data\Raw\behavior\'));
            testCase.verifyTrue(is_under('/mnt/cup/braininit/Data/Raw/behavior/u/x.mat', ...
                '/mnt/cup/braininit/Data/Raw/behavior'));
            testCase.verifyFalse(is_under('\\cup\braininit\Data\Raw\behavior2\x.mat', ...
                '\\cup\braininit\Data\Raw\behavior'));
            testCase.verifyFalse(is_under('', '\\cup\braininit'));
        end

        function testCheckRunsOnceADayEvenWhenNothingIsSent(testCase)
            % Nothing missing, or the same sessions held back: the check
            % still isn't run again that day.
            none = TestSessionMissingRecords.example_missing();
            none = none([]);
            calls = containers.Map();
            not_again = @() TestSessionMissingRecords.must_not_check();
            testCase.verifyFalse(testCase.report(@() none, hours(0), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(not_again, hours(5), testCase.recorder(calls)));
            testCase.verifyError(@() testCase.report(not_again, hours(24), ...
                testCase.recorder(calls)), 'test:called');
            testCase.verifyEqual(double(calls.Count), 0);

            delete(testCase.StateFile);
            report = @(fn, at) report_sessions_missing_records(fn, ...
                'state_file', testCase.StateFile, 'slack_fn', testCase.recorder(calls), ...
                'now', testCase.T0 + at, 'repeat_days', 2);
            find_fn = @() TestSessionMissingRecords.example_missing();
            testCase.verifyTrue(report(find_fn, hours(0)));
            testCase.verifyFalse(report(find_fn, hours(24)));  % held back
            testCase.verifyFalse(report(not_again, hours(30)));
            testCase.verifyEqual(double(calls.Count), 1);
        end

        function testStateWithoutCheckTimeIsChecked(testCase)
            % The state file left by the version before this one: checked
            % when the message was sent.
            state = struct('ids', {{}}, 'sent_at', testCase.T0); %#ok<NASGU>
            save(testCase.StateFile, 'state');
            calls = containers.Map();
            testCase.verifyWarningFree(@() testCase.report( ...
                @() TestSessionMissingRecords.must_not_check(), hours(2), ...
                testCase.recorder(calls)));
        end

        function testFollowUpFailuresAreReported(testCase)
            % Never retried once the session row is in, so they go to the
            % populate errors.
            session_details_failures();
            key = struct('subject_fullname', 'jk8386_jk139', 'session_date', '2026-12-06', ...
                'session_number', 0);
            session_details_failures(key, MException('test:video', 'video'));
            key.session_number = 1;
            session_details_failures(key, MException('test:water', 'water'));
            [keys, errors] = session_details_failures();
            testCase.verifyEqual([keys.session_number], [0 1]);
            testCase.verifyEqual({errors.identifier}, {'test:video', 'test:water'});
            [keys, errors] = session_details_failures();
            testCase.verifyEmpty(keys);
            testCase.verifyEmpty(errors);

            code = TestSessionMissingRecords.source('schemas/+acquisition/Session.m');
            details = regexp(code, 'self\.insertSessionDetailsFromFile_Towers\(key, data\.log\);.*?\n\s*end', ...
                'match', 'once');
            testCase.verifySubstring(details, 'session_details_failures(key,');
            code = TestSessionMissingRecords.source('scripts/populate_tables.m');
            testCase.verifyNotEmpty(regexp(code, ['populate_and_collect_errors\(populate_errors, ' ...
                '''acquisition\.Session''\);\s*\[details_keys, details_errors\] = ' ...
                'session_details_failures\(\);\s*populate_errors = add_populate_failure\(' ...
                'populate_errors, \.\.\.\s*[^\n]*details_keys, details_errors\);'], 'once'));
        end

        function testReadBehaviorFileWithoutAPathReturnsZero(testCase)
            % A data_dir without new_remote_path_behavior_file: status 0, as
            % for any file that can't be read, not an error.
            key = struct('subject_fullname', 'x', 'session_date', '2026-12-01', 'session_number', 0);
            status = NaN;
            evalc('status = lab.utils.read_behavior_file(key, struct(''task'', ''Towers''));');
            testCase.verifyEqual(status, 0);
        end

        function testLongSlackTextIsCutAtALineEnd(testCase)
            % Cut text doesn't leave a link or entity half open, and fields
            % keep within Slack's 2000 characters.
            code = strjoin(TestScheduledTaskScripts.read_lines( ...
                'utils/miscelaneous/send_slack_notification_rich.m'), newline);
            body = regexp(code, 'function text = fit_block_text\(.*?\nend\n', 'match', 'once');
            testCase.assertNotEmpty(body);
            folder = tempname;
            mkdir(folder);
            testCase.addTeardown(@() rmdir(folder, 's'));
            fid = fopen(fullfile(folder, 'fit_block_text.m'), 'w');
            fwrite(fid, body);
            fclose(fid);
            addpath(folder);
            testCase.addTeardown(@() rmpath(folder));
            fit = @(varargin) feval('fit_block_text', varargin{:});

            short = 'short <https://x|link> &amp; text';
            testCase.verifyEqual(fit(short), short);
            lines = [repmat('a', 1, 2000) newline '<https://x|' repmat('b', 1, 2000) '>'];
            cut = fit(lines);
            testCase.verifyLessThanOrEqual(numel(cut), 3000);
            testCase.verifyTrue(startsWith(cut, [repmat('a', 1, 2000) newline '_...']));
            one_line = [repmat('a', 1, 2970) '<https://example.org|link>' repmat('c', 1, 100)];
            testCase.verifyEmpty(strfind(fit(one_line), '<'));
            one_line = [repmat('a', 1, 2978) '&amp;' repmat('c', 1, 100)];
            testCase.verifyEmpty(strfind(fit(one_line), '&'));
            testCase.verifyLessThanOrEqual(numel(fit(repmat('a', 1, 5000), 2000)), 2000);
            testCase.verifySubstring(code, ...
                'field_item.text = fit_block_text([''*'' field.title ''*'' newline field.value], 2000);');
        end

        function testVideoCopyErrorKeepsItsStackTrace(testCase)
            code = TestSessionMissingRecords.source('scripts/copy_video_files/copy_video_files_script.m');
            testCase.verifySubstring(code, 'copy_errors{end+1} = copy_err;');
            testCase.verifySubstring(code, 'type_error_info.stack = copy_errors{1}.stack;');
            testCase.verifyNotEmpty(regexp(code, ...
                'notify_scheduled_task_failure\(task_name, rig, sprintf\([^;]*error_options\{:\}\);', 'once'));
        end

        function testRunsThatWillBeFlaggedAreNotMissingFiles(testCase)
            % An unfinished run from today or yesterday with no file is most
            % likely aborted: it is flagged two nights later, not logged as a
            % missing file meanwhile.
            code = TestSessionMissingRecords.source('scripts/copy_behavior_files/copy_remote_behavior_files.m');
            testCase.verifySubstring(code, ...
                'flaggable = unfinished && isempty(reason) && is_under(new_remote_file, behavior_root) && ...');
            testCase.verifySubstring(code, 'can_flag = flaggable && session_date <= latest_aborted;');
            testCase.verifyNotEmpty(regexp(code, ...
                'elseif flaggable\s*continue\s*elseif recent\s*missing_files\{end\+1\}', 'once'));
        end

        function testMissingRigDriveIsNotAnAbortedRun(testCase)
            % A file saved to a drive or share that isn't there tonight
            % (a disconnected D:) isn't "no file on the rig".
            code = strjoin(TestScheduledTaskScripts.read_lines( ...
                'scripts/copy_behavior_files/copy_remote_behavior_files.m'), newline);
            body = regexp(code, 'function reachable = local_root_reachable\(.*?\nend\n', 'match', 'once');
            testCase.assertNotEmpty(body);
            folder = tempname;
            mkdir(folder);
            testCase.addTeardown(@() rmdir(folder, 's'));
            fid = fopen(fullfile(folder, 'local_root_reachable.m'), 'w');
            fwrite(fid, body);
            fclose(fid);
            addpath(folder);
            testCase.addTeardown(@() rmpath(folder));
            reachable = @(p) feval('local_root_reachable', p);
            system_drive = getenv('SystemDrive');  % C: on Windows
            if ispc && ~isempty(system_drive)
                testCase.verifyTrue(reachable([system_drive '\Data\Raw\behavior\x.mat']));
            end
            % A drive letter that no machine here has.
            missing_drive = '';
            for letter = 'QRSTUVWXYZ'
                if ~isfolder([letter ':\'])
                    missing_drive = letter;
                    break
                end
            end
            testCase.assumeNotEmpty(missing_drive);
            testCase.verifyFalse(reachable([missing_drive ':\Data\x.mat']));
            testCase.verifyFalse(reachable('\\no-such-server-u19\share\x.mat'));
            testCase.verifyFalse(reachable('relative\x.mat'));
            testCase.verifyFalse(reachable(''));
        end

        function testFigCopyDoesNotHideAFailedBehaviorCopy(testCase)
            code = TestSessionMissingRecords.source( ...
                'scripts/copy_behavior_files/copy_single_behavior_file_cup.m');
            testCase.verifyEmpty(regexp(code, '\[status,\s*msg\]\s*=\s*copyfile\(local_fig_file', 'once'), ...
                'A successful .fig copy overwrites the status of the failed behavior file copy.');
        end

        function testPopulateTablesReportsMissingRecords(testCase)
            code = TestSessionMissingRecords.source('scripts/populate_tables.m');
            % Passed as a function, so it isn't run again on a day already
            % reported (populate_tables runs every hour).
            testCase.verifySubstring(code, ...
                'report_sessions_missing_records(@find_sessions_missing_records);');
            % Cup checks have a time budget.
            code = TestSessionMissingRecords.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifySubstring(code, 'addParameter(p, ''file_check_seconds'', 120, @isnumeric);');
            testCase.verifySubstring(code, ...
                'if file_check_spent >= opt.file_check_seconds');
            % Newest first, so the ones left unknown are the oldest.
            testCase.verifySubstring(code, 'for i = fliplr(newest_first(:)'')');
            code = TestSessionMissingRecords.source('scripts/populate_tables.m');
            % Still the last line, so populate errors include this step's.
            testCase.verifyNotEmpty(regexp(code, ...
                'report_populate_errors\(populate_errors\);?\s*$', 'once'));
        end

        function testChangedFilesParse(testCase)
            files = {'schemas/+acquisition/Session.m', ...
                     'schemas/+acquisition/SessionBlock.m', ...
                     'schemas/+behavior/TowersSession.m', ...
                     'scripts/copy_behavior_files/copy_remote_behavior_files.m', ...
                     'scripts/copy_behavior_files/copy_single_behavior_file_cup.m', ...
                     'scripts/copy_behavior_files/copy_behavior_files_script.m', ...
                     'scripts/copy_video_files/copy_remote_video_files.m', ...
                     'scripts/copy_video_files/copy_video_files_script.m', ...
                     'scripts/populate_tables.m', ...
                     'utils/miscelaneous/find_sessions_missing_records.m', ...
                     'utils/miscelaneous/report_sessions_missing_records.m', ...
                     'utils/miscelaneous/collate_messages.m', ...
                     'utils/miscelaneous/send_slack_notification_rich.m', ...
                     'schemas/+lab/+utils/read_behavior_file.m', ...
                     'schemas/+thermal/ThermalSession.m', ...
                     'schemas/generic_manipulation/ManipulationSession.m', ...
                     'schemas/generic_subtask/SubtaskBlock.m', ...
                     'schemas/generic_subtask/SubtaskSession.m', ...
                     'schemas/+behavior_subtask/TwolickspoutsBlock.m', ...
                     'schemas/+behavior_subtask/TwolickspoutsSession.m', ...
                     'utils/miscelaneous/report_populate_errors.m', ...
                     'utils/miscelaneous/session_details_failures.m', ...
                     'utils/miscelaneous/notify_scheduled_task_failure.m', ...
                     'utils/miscelaneous/report_schedule_population.m', ...
                     'scripts/populate_schedule_for_tomorrow.m'};
            for i = 1:numel(files)
                messages = checkcode(fullfile(TestScheduledTaskScripts.repo_root(), files{i}));
                bad = regexp({messages.message}, 'Parse error|unterminated|Invalid', 'once');
                testCase.verifyTrue(all(cellfun(@isempty, bad)), ...
                    sprintf('%s does not parse: %s', files{i}, strjoin({messages.message}, '; ')));
            end
        end

    end
end


function delete_if_exists(file)
    if exist(file, 'file')
        delete(file);
    end
end
