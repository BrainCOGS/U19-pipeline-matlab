classdef TestCopyFailureCollation < matlab.unittest.TestCase
% Tests that the nightly copy jobs report every failed copy in one alert
% (collate_messages) instead of only the last one, and that one failure doesn't
% hide or stop the others.

    methods(Static)
        function code = source(relative_path)
        % Source without full-line comments.
            code = strjoin(TestScheduledTaskScripts.read_lines(relative_path), newline);
            code = regexprep(code, '^\s*%[^\n]*', '', 'lineanchors');
        end
    end

    methods(Test)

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

        function testCopyJobsCollateTheirFailures(testCase)
            for f = {'scripts/copy_behavior_files/copy_remote_behavior_files.m', ...
                     'scripts/copy_video_files/copy_remote_video_files.m'}
                code = TestCopyFailureCollation.source(f{1});
                testCase.verifyNotEmpty(regexp(code, 'collate_messages\(', 'once'), ...
                    sprintf('%s reports only its last copy failure', f{1}));
            end
            % The video job sends one alert per run, not one per video type.
            code = TestCopyFailureCollation.source( ...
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

        function testVideoCopyErrorKeepsItsStackTrace(testCase)
            code = TestCopyFailureCollation.source('scripts/copy_video_files/copy_video_files_script.m');
            testCase.verifyNotEmpty(regexp(code, ...
                'if isempty\(first_error\)\s*first_error = copy_err;', 'once'));
            testCase.verifySubstring(code, 'type_error_info.stack = first_error.stack;');
            testCase.verifyNotEmpty(regexp(code, ...
                'notify_scheduled_task_failure\(task_name, rig, sprintf\([^;]*error_options\{:\}\);', 'once'));
        end

        function testFigCopyDoesNotHideAFailedBehaviorCopy(testCase)
            code = TestCopyFailureCollation.source( ...
                'scripts/copy_behavior_files/copy_single_behavior_file_cup.m');
            testCase.verifyEmpty(regexp(code, '\[status,\s*msg\]\s*=\s*copyfile\(local_fig_file', 'once'), ...
                'A successful .fig copy overwrites the status of the failed behavior file copy.');
        end

        function testOneBadPathDoesNotStopTheCopy(testCase)
            % get_path_from_official_dir can throw on a malformed path; that
            % session is reported and the others are still copied. Every path
            % lookup is inside a try.
            code = TestCopyFailureCollation.source( ...
                'scripts/copy_behavior_files/copy_remote_behavior_files.m');
            code_lines = strtrim(strsplit(code, newline));
            calls = find(contains(code_lines, 'get_path_from_official_dir('));
            testCase.verifyNotEmpty(calls);
            for c = calls
                testCase.verifyTrue(any(strcmp(code_lines(max(1, c - 3):c - 1), 'try')), ...
                    sprintf('the path lookup on line %d is not inside a try', c));
            end
        end

        function testCollatedMessagesCanNameWhatTheyList(testCase)
            msg = collate_messages({'a: /data/failure(s).mat'}, 10, [], 'session(s)');
            testCase.verifyTrue(startsWith(msg, sprintf('1 session(s):\n- a: /data/failure(s).mat')));
        end

        function testChangedFilesParse(testCase)
            files = {'utils/miscelaneous/collate_messages.m', ...
                     'scripts/copy_behavior_files/copy_remote_behavior_files.m', ...
                     'scripts/copy_behavior_files/copy_single_behavior_file_cup.m', ...
                     'scripts/copy_behavior_files/copy_behavior_files_script.m', ...
                     'scripts/copy_video_files/copy_remote_video_files.m', ...
                     'scripts/copy_video_files/copy_video_files_script.m'};
            for i = 1:numel(files)
                messages = checkcode(fullfile(TestScheduledTaskScripts.repo_root(), files{i}));
                bad = regexp({messages.message}, 'Parse error|unterminated|Invalid', 'once');
                testCase.verifyTrue(all(cellfun(@isempty, bad)), ...
                    sprintf('%s does not parse: %s', files{i}, strjoin({messages.message}, '; ')));
            end
        end

    end
end
