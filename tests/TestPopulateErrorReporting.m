classdef TestPopulateErrorReporting < matlab.unittest.TestCase
% Tests for reporting populate_tables' failures to Slack
% (populate_and_collect_errors, add_populate_failure, report_populate_errors)
% and for the ingest tables throwing their errors instead of printing them.
%
% Regression context: maze levels set for "today and all future days" went
% back to the old level the next day (jk8386_jk139, jk8386_jk140). The rig
% GUI takes a level-0 day's level from the subject's last behavior.TowersBlock
% row, and TowersBlock had no rows for nearly all sessions since 2026-11-25.
% TowersBlock.makeTuples printed its insert error and returned, so populate
% never saw it, and populate_tables dropped the errors populate does return.
% The failure showed up nowhere for two weeks.
%
% The reporting is tested with a stand-in for send_slack_notification_rich and
% a temporary state file, so these run without a database.

    properties
        StateFile
        T0 = datetime(2026, 12, 7, 10, 0, 0)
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

        function results = towers_failures()
            keys = struct( ...
                'subject_fullname', {'jk8386_jk139', 'jk8386_jk140', 'jk8386_jk139'}, ...
                'session_date', {'2026-12-06', '2026-12-06', '2026-12-05'}, ...
                'session_number', {0, 0, 0});
            root = MException('MySQL:Error', ...
                'Cannot add or update a child row: a foreign key constraint fails');
            errors = [ ...
                addCause(MException('behavior:TowersBlock:InsertFailed', ...
                    'Could not insert the blocks of /data/jk139.mat: %s', root.message), root); ...
                addCause(MException('behavior:TowersBlock:InsertFailed', ...
                    'Could not insert the blocks of /data/jk140.mat: %s', root.message), root); ...
                MException('behavior:TowersBlock:FileUnreadable', ...
                    'Could not open behavioral file /data/old.mat: <missing>')];
            results = add_populate_failure(add_populate_failure(), ...
                'behavior.TowersBlock', keys, errors);
        end

        function value = option(args, name)
            idx = find(strcmp(args(1:end-1), name), 1);
            value = args{idx + 1};
        end

        function code = source(relative_path)
        % Source without full-line comments.
            code = strjoin(TestScheduledTaskScripts.read_lines(relative_path), newline);
            code = regexprep(code, '^\s*%[^\n]*', '', 'lineanchors');
        end
    end

    methods
        function sent = report(testCase, results, at, slack_fn)
            sent = report_populate_errors(results, 'state_file', testCase.StateFile, ...
                'mention_users', {'S0DEVS'}, 'slack_fn', slack_fn, ...
                'now', testCase.T0 + at);
        end

        function fn = recorder(~, calls)
            fn = @(varargin) TestPopulateErrorReporting.record_call(calls, varargin{:});
        end
    end

    methods(Test)

        % ---- report_populate_errors ----

        function testNoFailuresSendNothing(testCase)
            testCase.verifyFalse(testCase.report(add_populate_failure(), hours(0), ...
                @(varargin) error('test:called', 'must not be called')));
        end

        function testFailuresAreSentToSlack(testCase)
            calls = containers.Map();
            testCase.verifyTrue(testCase.report( ...
                TestPopulateErrorReporting.towers_failures(), hours(0), testCase.recorder(calls)));
            testCase.verifyEqual(double(calls.Count), 1);
            args = calls('call1');
            testCase.verifyEqual(args{1}, 'dev_notifications');
            testCase.verifyEqual(TestPopulateErrorReporting.option(args, 'mention_users'), {'S0DEVS'});
            testCase.verifySubstring(TestPopulateErrorReporting.option(args, 'text'), '3 failure(s) in 1 step(s)');

            sections = TestPopulateErrorReporting.option(args, 'sections');
            testCase.verifyNumElements(sections, 1);
            testCase.verifyEqual(sections{1}.title, 'behavior.TowersBlock: 3 failed');
            text = sections{1}.text;
            % Errors with the same root cause are grouped, most common first,
            % each with an example key.
            testCase.verifySubstring(text, ...
                '- 2x Could not insert the blocks of /data/jk139.mat: Cannot add or update');
            testCase.verifySubstring(text, ...
                'subject_fullname=jk8386_jk139, session_date=2026-12-06, session_number=0');
            testCase.verifySubstring(text, '- 1x Could not open behavioral file /data/old.mat');
            testCase.verifyLessThan(strfind(text, '- 2x'), strfind(text, '- 1x'));
            % Slack would read <...> as a link.
            testCase.verifySubstring(text, '&lt;missing&gt;');
        end

        function testSameFailingStepsAreSentOncePerRepeatHours(testCase)
            calls = containers.Map();
            failures = TestPopulateErrorReporting.towers_failures();
            testCase.verifyTrue(testCase.report(failures, hours(0), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(failures, hours(1), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(failures, hours(23), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(failures, hours(25), testCase.recorder(calls)));
            testCase.verifyEqual(double(calls.Count), 2);
        end

        function testNewFailingStepIsSentAtOnce(testCase)
            calls = containers.Map();
            failures = TestPopulateErrorReporting.towers_failures();
            testCase.verifyTrue(testCase.report(failures, hours(0), testCase.recorder(calls)));
            more = add_populate_failure(failures, 'ingest_subtasks', struct([]), ...
                MException('test:subtasks', 'subtask failed'));
            testCase.verifyTrue(testCase.report(more, hours(1), testCase.recorder(calls)));
            sections = TestPopulateErrorReporting.option(calls('call2'), 'sections');
            testCase.verifyEqual(sections{2}.title, 'ingest_subtasks: 1 failed');
            testCase.verifySubstring(sections{2}.text, '- 1x subtask failed');
        end

        function testClearedFailuresAreAnnouncedOnce(testCase)
            calls = containers.Map();
            testCase.verifyTrue(testCase.report( ...
                TestPopulateErrorReporting.towers_failures(), hours(0), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(add_populate_failure(), hours(1), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(add_populate_failure(), hours(2), testCase.recorder(calls)));
            testCase.verifyEqual(double(calls.Count), 2);
            args = calls('call2');
            testCase.verifySubstring(TestPopulateErrorReporting.option(args, 'title'), 'cleared');
            testCase.verifySubstring(TestPopulateErrorReporting.option(args, 'text'), 'behavior.TowersBlock');
        end

        function testSlackErrorIsAWarningAndSentNextRun(testCase)
            failures = TestPopulateErrorReporting.towers_failures();
            testCase.verifyWarning(@() testCase.report(failures, hours(0), ...
                @(varargin) error('MySQL:Error', 'Access denied')), ...
                'report_populate_errors:SlackFailed');
            calls = containers.Map();
            testCase.verifyTrue(testCase.report(failures, hours(1), testCase.recorder(calls)));
        end

        function testMessageSlackDidNotAcceptIsSentNextRun(testCase)
            % send_slack_notification_rich warns and returns false instead of
            % throwing, e.g. when the webhook is missing.
            failures = TestPopulateErrorReporting.towers_failures();
            sent = testCase.verifyWarning(@() testCase.report(failures, hours(0), ...
                @(varargin) false), 'report_populate_errors:SlackFailed');
            testCase.verifyFalse(sent);
            calls = containers.Map();
            testCase.verifyTrue(testCase.report(failures, hours(1), testCase.recorder(calls)));
        end

        function testNewFailureOfAFailingStepIsSentAtOnce(testCase)
            % A step that keeps failing (e.g. old sessions that never ingest)
            % must not hide a new key failing in the same step.
            calls = containers.Map();
            failures = TestPopulateErrorReporting.towers_failures();
            testCase.verifyTrue(testCase.report(failures, hours(0), testCase.recorder(calls)));
            new_key = struct('subject_fullname', 'jk8386_jk141', ...
                'session_date', '2026-12-07', 'session_number', 0);
            more = add_populate_failure(add_populate_failure(), 'behavior.TowersBlock', ...
                [failures.keys(:); new_key], [failures.errors(:); MException('test:new', 'new failure')]);
            testCase.verifyTrue(testCase.report(more, hours(1), testCase.recorder(calls)));
            % Fewer failures are not news.
            fewer = add_populate_failure(add_populate_failure(), 'behavior.TowersBlock', ...
                failures.keys(1), failures.errors(1));
            testCase.verifyFalse(testCase.report(fewer, hours(2), testCase.recorder(calls)));
            testCase.verifyEqual(double(calls.Count), 2);
        end

        function testKeylessStepWithChangingTextIsNotNew(testCase)
            % A step without keys is the same failure while its error
            % identifier is, even if the message names a new date or count.
            calls = containers.Map();
            first = add_populate_failure(add_populate_failure(), 'populate_schedule_for_tomorrow', ...
                struct([]), MException('test:schedule', 'Duplicate entry for 2026-12-08'));
            later = add_populate_failure(add_populate_failure(), 'populate_schedule_for_tomorrow', ...
                struct([]), MException('test:schedule', 'Duplicate entry for 2026-12-09'));
            testCase.verifyTrue(testCase.report(first, hours(0), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(later, hours(1), testCase.recorder(calls)));
            testCase.verifyEqual(double(calls.Count), 1);
        end

        function testKeyFailingForAnotherReasonIsNew(testCase)
            % A key already reported for a missing task level that now fails
            % on another foreign key is a new failure.
            calls = containers.Map();
            key = struct('subject_fullname', 'jk8386_jk139', 'session_date', '2026-12-06', ...
                'session_number', 0);
            wrapped = @(id, msg) addCause(MException('acquisition:Session:InsertFailed', ...
                'Could not insert session: %s', msg), MException(id, msg));
            first = add_populate_failure(add_populate_failure(), 'acquisition.Session', key, ...
                wrapped('acquisition:Session:TaskLevelMissing', 'no Towers level 8'));
            later = add_populate_failure(add_populate_failure(), 'acquisition.Session', key, ...
                wrapped('MySQL:Error', 'a foreign key constraint fails (location)'));
            testCase.verifyTrue(testCase.report(first, hours(0), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(first, hours(1), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(later, hours(2), testCase.recorder(calls)));
        end

        function testKeylessErrorsWithoutIdentifierAreToldApart(testCase)
            % error('...') without an identifier: told apart by the message,
            % with the numbers (dates, counts) taken out.
            calls = containers.Map();
            step = @(msg) add_populate_failure(add_populate_failure(), ...
                'populate_schedule_for_tomorrow', struct([]), MException('', msg));
            testCase.verifyTrue(testCase.report(step('2 entries failed on 2026-12-08'), ...
                hours(0), testCase.recorder(calls)));
            testCase.verifyFalse(testCase.report(step('3 entries failed on 2026-12-09'), ...
                hours(1), testCase.recorder(calls)));
            testCase.verifyTrue(testCase.report(step('Could not connect to the database'), ...
                hours(2), testCase.recorder(calls)));
        end

        function testStateWithoutIdsStillAnnouncesTheClear(testCase)
            % The state file left by the version before this one still says
            % which steps were failing, so their clearing is announced.
            state = struct('steps', {{'behavior.TowersBlock'}}, 'sent_at', testCase.T0); %#ok<NASGU>
            save(testCase.StateFile, 'state');
            calls = containers.Map();
            testCase.verifyTrue(testCase.report(add_populate_failure(), hours(1), testCase.recorder(calls)));
            testCase.verifySubstring(TestPopulateErrorReporting.option(calls('call1'), 'text'), ...
                'behavior.TowersBlock');
        end

        function testStateWithoutIdsSendsAgain(testCase)
            % A state file from before failures were kept by key.
            state = struct('steps', {{'behavior.TowersBlock'}}, 'sent_at', testCase.T0); %#ok<NASGU>
            save(testCase.StateFile, 'state');
            calls = containers.Map();
            testCase.verifyTrue(testCase.report(TestPopulateErrorReporting.towers_failures(), ...
                hours(1), testCase.recorder(calls)));
        end

        % ---- add_populate_failure / populate_and_collect_errors ----

        function testStepsWithoutErrorsAreNotAdded(testCase)
            results = add_populate_failure();
            results = add_populate_failure(results, 'acquisition.Session', struct([]), struct([]));
            results = add_populate_failure(results, 'acquisition.Session', struct([]), MException.empty);
            testCase.verifyEmpty(results);
        end

        function testTableThatFailsToLoadIsRecorded(testCase)
        % populate_tables goes on with the other tables.
            results = populate_and_collect_errors(add_populate_failure(), 'no_such_schema.NoSuchTable');
            testCase.verifyNumElements(results, 1);
            testCase.verifyEqual(results.step, 'no_such_schema.NoSuchTable');
            testCase.verifyClass(results.errors, 'MException');
        end

        % ---- wiring, checked at source level (needs a database to run) ----

        function testIngestTablesThrowInsertErrors(testCase)
            files = {'schemas/+acquisition/SessionBlock.m', ...
                     'schemas/+behavior/TowersSession.m', ...
                     'schemas/+behavior/TowersBlock.m'};
            inserts = {'insertSessionBlockFromFile', 'insertTowersSessionFromFile', ...
                       'insertTowersBlockFromFile'};
            for i = 1:numel(files)
                code = TestPopulateErrorReporting.source(files{i});
                testCase.verifyEmpty(regexp(code, 'Error in here', 'once'), ...
                    sprintf('%s still prints its insert error', files{i}));
                testCase.verifyNotEmpty(regexp(code, ['self\.' inserts{i} ...
                    '\([^\n]*\n\s*catch\s+err\s*\n\s*throw\('], 'once'), ...
                    sprintf('%s does not throw when %s fails', files{i}, inserts{i}));
            end
        end

        function testChangedFilesParse(testCase)
        % The wiring above is only checked as text.
            files = {'schemas/+acquisition/SessionBlock.m', ...
                     'schemas/+behavior/TowersSession.m', ...
                     'schemas/+behavior/TowersBlock.m', ...
                     'scripts/populate_tables.m'};
            for i = 1:numel(files)
                messages = checkcode(fullfile(TestScheduledTaskScripts.repo_root(), files{i}));
                bad = regexp({messages.message}, 'Parse error|unterminated|Invalid', 'once');
                testCase.verifyTrue(all(cellfun(@isempty, bad)), ...
                    sprintf('%s does not parse: %s', files{i}, strjoin({messages.message}, '; ')));
            end
        end

        function testPopulateTablesReportsEveryFailure(testCase)
            code = TestPopulateErrorReporting.source('scripts/populate_tables.m');
            testCase.verifyEmpty(regexp(code, '(?<![\w.])populate\s*\(', 'once'), ...
                'A populate call bypasses populate_and_collect_errors.');
            n_catch = numel(regexp(code, '^\s*catch\>', 'lineanchors'));
            n_recorded = numel(regexp(code, ['^\s*catch\s+err\s*\n\s*populate_errors\s*=\s*' ...
                'add_populate_failure\(populate_errors,'], 'lineanchors'));
            testCase.verifyGreaterThan(n_catch, 0);
            testCase.verifyEqual(n_recorded, n_catch, 'A catch drops its error.');
            testCase.verifyNotEmpty(regexp(code, ...
                'report_populate_errors\(populate_errors\);?\s*$', 'once'), ...
                'populate_tables does not end by reporting its errors.');
        end

    end
end


function delete_if_exists(file)
    if exist(file, 'file')
        delete(file);
    end
end
