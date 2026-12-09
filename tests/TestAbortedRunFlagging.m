classdef TestAbortedRunFlagging < matlab.unittest.TestCase
% Tests that the rig's copy job flags as invalid_session only runs aborted
% before ViRMEn saved a file, and only when it can tell the file is really
% missing (cup and the rig's drive are reachable).

    methods(Test)

        function testOnlyAbortedRunsAreFlagged(testCase)
            % The copy job flags a session only when it is unfinished, was
            % never ingested, ran before yesterday, and has no file on the
            % rig or on cup while cup is reachable.
            code = TestScheduledTaskScripts.source( ...
                'scripts/copy_behavior_files/copy_remote_behavior_files.m');
            testCase.verifyNotEmpty(regexp(code, ['unfinished = ~isempty\(behavior_root\) && ' ...
                '~session_info\(i\)\.is_finished && \.\.\.\s*' ...
                '~ismember\(session_key_id\(session_info\(i\)\), ingested_ids\);'], 'once'));
            testCase.verifySubstring(code, 'latest_aborted = datetime(''today'') - days(2);');
            testCase.verifySubstring(code, 'ingested = fetch(to_copy & proj(acquisition.Session));');
            testCase.verifyNotEmpty(regexp(code, ['if isfile\(session_info\(i\)\.local_path_behavior_file\)' ...
                '.*?\n        continue\n    end'], 'once'), 'a file on the rig is never flagged');
            % The behavior folder on cup (where every behavior file goes, not
            % the rig's folder) is reachable and holds the session's path, so
            % an outage or another share isn't "no file".
            testCase.verifyNotEmpty(regexp(code, ['flaggable = unfinished && isempty\(problem\) && ' ...
                'is_under\(new_remote_file, behavior_root\) && \.\.\.\s*' ...
                'local_root_reachable\(session_info\(i\)\.local_path_behavior_file, reachable_roots\);'], 'once'), ...
                'a session is flagged while the rig''s drive for its file is missing');
            % Only a recent session is listed, and only a flaggable one
            % before yesterday is flagged; cup isn't looked up for the rest.
            testCase.verifyNotEmpty(regexp(code, ['if ~recent && ~unfinished\s*continue\s*end'], 'once'));
            testCase.verifyNotEmpty(regexp(code, ['if ~recent && ~flaggable\s*continue\s*end\s*' ...
                'if isempty\(problem\) && isfile\(new_remote_file\)\s*continue\s*end\s*' ...
                'if ~isempty\(problem\)\s*problem = [^\n]*\n\s*end\s*' ...
                'if ~flaggable\s*missing_files\{end\+1\}[^\n]*\n[^\n]*\n\s*' ...
                'elseif session_date <= latest_aborted'], 'once'), ...
                'cup is looked up for a session that can be neither listed nor flagged');
            testCase.verifyEqual(numel(regexp(code, 'update\(')), 1);
            % A flaggable run from today or yesterday is neither listed nor
            % flagged: the only other missing file is a flag that failed.
            testCase.verifyEqual(numel(strfind(code, 'missing_files{end+1}')), 2);
            testCase.verifyNotEmpty(regexp(code, ['\[~, local_path\] = lab\.utils\.get_path_from_official_dir\(' ...
                'custom\.BehaviorRootDataDir\);\s*if ~isempty\(local_path\) && isfolder\(local_path\)\s*' ...
                'root = local_path;'], 'once'));
            % The log line naming them is collated like the missing files.
            code = TestScheduledTaskScripts.source( ...
                'scripts/copy_behavior_files/copy_behavior_files_script.m');
            testCase.verifySubstring(code, 'collate_messages(aborted_runs, ''session(s)'')');
        end

        function testIsUnderComparesWholeFolders(testCase)
            % The copy job's prefix test, run on its own: a sibling folder
            % whose name starts the same isn't inside.
            is_under = TestScheduledTaskScripts.local_function(testCase, ...
                'scripts/copy_behavior_files/copy_remote_behavior_files.m', 'is_under');
            testCase.verifyTrue(is_under('\\cup\braininit\Data\Raw\behavior\u\s\x.mat', ...
                '\\CUP\braininit\Data\Raw\behavior\'));
            testCase.verifyTrue(is_under('/mnt/cup/braininit/Data/Raw/behavior/u/x.mat', ...
                '/mnt/cup/braininit/Data/Raw/behavior'));
            testCase.verifyFalse(is_under('\\cup\braininit\Data\Raw\behavior2\x.mat', ...
                '\\cup\braininit\Data\Raw\behavior'));
            testCase.verifyFalse(is_under('', '\\cup\braininit'));
        end

        function testMissingRigDriveIsNotAnAbortedRun(testCase)
            % A file saved to a drive or share that isn't there tonight
            % (a disconnected D:) isn't "no file on the rig".
            local_root_reachable = TestScheduledTaskScripts.local_function(testCase, ...
                'scripts/copy_behavior_files/copy_remote_behavior_files.m', 'local_root_reachable');
            reachable = @(path) local_root_reachable(path, containers.Map());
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

        function testChangedFilesParse(testCase)
            files = {'scripts/copy_behavior_files/copy_remote_behavior_files.m', ...
                     'scripts/copy_behavior_files/copy_behavior_files_script.m'};
            TestScheduledTaskScripts.verify_files_parse(testCase, files);
        end

    end
end
