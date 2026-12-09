classdef TestSessionIngestion < matlab.unittest.TestCase
% Tests that acquisition.Session reports why a session isn't ingested
% (#99), keeps the task it was started as (#105), and reports follow-up record
% failures it never retries (#110).

    methods(Static)
        function code = source(relative_path)
        % Source without full-line comments.
            code = strjoin(TestScheduledTaskScripts.read_lines(relative_path), newline);
            code = regexprep(code, '^\s*%[^\n]*', '', 'lineanchors');
        end
    end

    methods(Test)

        function testSessionInsertErrorsAreReported(testCase)
            % Printed errors never reached populate_tables' report.
            code = TestSessionIngestion.source('schemas/+acquisition/Session.m');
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
            code = TestSessionIngestion.source('schemas/+acquisition/Session.m');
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

            code = TestSessionIngestion.source('schemas/+acquisition/Session.m');
            details = regexp(code, 'self\.insertSessionDetailsFromFile_Towers\(key, data\.log\);.*?\n\s*end', ...
                'match', 'once');
            testCase.verifySubstring(details, 'session_details_failures(key,');
            code = TestSessionIngestion.source('scripts/populate_tables.m');
            testCase.verifyNotEmpty(regexp(code, ['populate_and_collect_errors\(populate_errors, ' ...
                '''acquisition\.Session''\);\s*\[details_keys, details_errors\] = ' ...
                'session_details_failures\(\);\s*populate_errors = add_populate_failure\(' ...
                'populate_errors, \.\.\.\s*[^\n]*details_keys, details_errors\);'], 'once'));
        end

        function testSessionReadsOnlyTheLog(testCase)
            % A file without a log variable isn't loaded in full every run.
            code = TestSessionIngestion.source('schemas/+acquisition/Session.m');
            testCase.verifySubstring(code, 'lab.utils.read_behavior_file(key, [], true);');
            code = TestSessionIngestion.source('schemas/+lab/+utils/read_behavior_file.m');
            testCase.verifySubstring(code, 'if only_log || data_dir.task == "Towers"');
            testCase.verifySubstring(code, 'if nargin < 2 || (isnumeric(data_dir) && isempty(data_dir))');
        end

        function testSessionKeepsItsTask(testCase)
            % Every session used to be stored as Towers; the task comes from
            % SessionStarted, which the Towers checks use too.
            code = TestSessionIngestion.source('schemas/+acquisition/Session.m');
            testCase.verifyNotEmpty(regexp(code, ...
                'key\.task = fetch1\(acquisition\.SessionStarted & struct\(', 'once'));
            % A level the task doesn't have is a clear error (reported until
            % it is added), never a session stored as Towers.
            testCase.verifyNotEmpty(regexp(code, ['if ~exists\(task\.TaskLevelParameterSet & \.\.\.\s*' ...
                'struct\(''task'', key\.task, ''level'', key\.level, ''set_id'', key\.set_id\)\)\s*' ...
                'error\(''acquisition:Session:TaskLevelMissing'''], 'once'));
            testCase.verifyEmpty(strfind(code, 'key.task = ''Towers'''));
            % The level is checked once it is known.
            testCase.verifyLessThan(strfind(code, '[key.session_performance, ~, key.level'), ...
                strfind(code, 'if ~exists(task.TaskLevelParameterSet'));
            code = TestSessionIngestion.source('utils/miscelaneous/find_sessions_missing_records.m');
            testCase.verifyNotEmpty(regexp(code, ['towers = acquisition\.Session & ' ...
                'proj\(started & struct\(''task'', ''Towers''\)\)'], 'once'));
        end

        function testChangedFilesParse(testCase)
            files = {'schemas/+acquisition/Session.m', ...
                     'schemas/+lab/+utils/read_behavior_file.m', ...
                     'utils/miscelaneous/session_details_failures.m', ...
                     'scripts/populate_tables.m'};
            for i = 1:numel(files)
                messages = checkcode(fullfile(TestScheduledTaskScripts.repo_root(), files{i}));
                bad = regexp({messages.message}, 'Parse error|unterminated|Invalid', 'once');
                testCase.verifyTrue(all(cellfun(@isempty, bad)), ...
                    sprintf('%s does not parse: %s', files{i}, strjoin({messages.message}, '; ')));
            end
        end

    end
end
