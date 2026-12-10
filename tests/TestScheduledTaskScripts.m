classdef TestScheduledTaskScripts < matlab.unittest.TestCase
% Regression tests for the nightly scheduled-task copy scripts.
%
% These are source-level checks only: they read the scripts as text and never
% execute them, so they run anywhere. The copy scripts themselves only run on
% the Windows rig machines (hardcoded C:/Experiments, RigParameters, a live
% DataJoint connection), so executing them here is not possible.
%
% Regression context: startup_scheduled_tasks.m used to end with a bare
% `clearvars`, which wiped the *caller's* workspace because it is a script and
% shares the workspace of whatever invoked it. Every variable a copy script set
% before the call -- notably task_name -- was silently destroyed, so the error
% handler died with "Unrecognized function or variable 'task_name'" instead of
% reporting the real failure.

    properties(Constant)
        ScriptFiles = { ...
            fullfile('scripts', 'copy_behavior_files', 'copy_behavior_files_script.m'), ...
            fullfile('scripts', 'copy_video_files',    'copy_video_files_script.m'), ...
            fullfile('scripts', 'copy_noDB_files',     'copy_noDB_files_script.m')};
    end

    methods(Static)
        function root = repo_root()
            root = fileparts(fileparts(mfilename('fullpath')));
        end

        function lines = read_lines(relative_path)
            full_path = fullfile(TestScheduledTaskScripts.repo_root(), relative_path);
            txt = fileread(full_path);
            txt = strrep(txt, sprintf('\r\n'), newline);
            % Keep blank lines, so indices are real line numbers.
            lines = strsplit(txt, newline, 'CollapseDelimiters', false);
        end

        function idx = find_line(lines, pattern)
            hits = regexp(lines, pattern, 'once');
            idx = find(~cellfun(@isempty, hits), 1);
        end

        function code = source(relative_path)
        % Source without full-line comments.
            code = strjoin(TestScheduledTaskScripts.read_lines(relative_path), newline);
            code = regexprep(code, '^\s*%[^\n]*', '', 'lineanchors');
        end

        function verify_files_parse(testCase, files)
        % Each file (path relative to the repo) parses.
            for i = 1:numel(files)
                messages = checkcode(fullfile(TestScheduledTaskScripts.repo_root(), files{i}));
                bad = regexp({messages.message}, 'Parse error|unterminated|Invalid', 'once');
                testCase.verifyTrue(all(cellfun(@isempty, bad)), ...
                    sprintf('%s does not parse: %s', files{i}, strjoin({messages.message}, '; ')));
            end
        end
    end

    methods(Test)

        function testStartupDoesNotClearCallerWorkspace(testCase)
        % The core regression. startup_scheduled_tasks is invoked as a script,
        % so a bare `clearvars` / `clear` destroys the caller's variables. Any
        % clearing must name the variables to remove.
            lines = TestScheduledTaskScripts.read_lines('startup_scheduled_tasks.m');
            for i = 1:numel(lines)
                code = strtrim(regexprep(lines{i}, '%.*$', ''));
                testCase.verifyEmpty( ...
                    regexp(code, '^(clearvars|clear)\s*;?$', 'once'), ...
                    sprintf(['startup_scheduled_tasks.m line %d clears the whole ' ...
                             'caller workspace; this destroys task_name in the ' ...
                             'copy scripts. Name the variables to clear instead.'], i));
            end
        end

        function testStartupStillClearsItsOwnTemporaries(testCase)
        % Guard the other direction: the scoped clearvars should still tidy up
        % the loop/toolbox temporaries the script leaks into the workspace.
            lines = TestScheduledTaskScripts.read_lines('startup_scheduled_tasks.m');
            joined = strjoin(lines, ' ');
            expected = {'parent_path', 'projects_update', 'pipeline_path', ...
                        'project_path', 'i', 'tbxlist', 'path', 'mym_folder', ...
                        'toolbox_load', 'idx', 'folder'};
            clear_idx = TestScheduledTaskScripts.find_line(lines, '^\s*clearvars\s+\S');
            testCase.verifyNotEmpty(clear_idx, ...
                'startup_scheduled_tasks.m no longer clears its own temporaries.');
            for k = 1:numel(expected)
                testCase.verifyNotEmpty( ...
                    regexp(joined, ['clearvars[^;]*\<' expected{k} '\>'], 'once'), ...
                    sprintf('startup_scheduled_tasks.m leaks temporary "%s"', expected{k}));
            end
        end

        function testStateDefinedBeforeTryBlock(testCase)
        % successful_task must be assigned before the try, so an early throw
        % (e.g. the cd to a missing directory) still leaves the trailing
        % `if successful_task` check and the registry insert well defined.
            for i = 1:numel(TestScheduledTaskScripts.ScriptFiles)
                relative_path = TestScheduledTaskScripts.ScriptFiles{i};
                lines = TestScheduledTaskScripts.read_lines(relative_path);

                try_line    = TestScheduledTaskScripts.find_line(lines, '^\s*try\s*$');
                assign_line = TestScheduledTaskScripts.find_line(lines, '^\s*successful_task\s*=');
                name_line   = TestScheduledTaskScripts.find_line(lines, '^\s*task_name\s*=');

                testCase.verifyNotEmpty(try_line, ...
                    sprintf('%s has no try block', relative_path));
                testCase.verifyNotEmpty(assign_line, ...
                    sprintf('%s never assigns successful_task', relative_path));
                testCase.verifyNotEmpty(name_line, ...
                    sprintf('%s never assigns task_name', relative_path));

                testCase.verifyLessThan(assign_line, try_line, ...
                    sprintf(['%s first assigns successful_task inside the try ' ...
                             'block; an early throw leaves it undefined for the ' ...
                             'trailing success check.'], relative_path));
                testCase.verifyLessThan(name_line, try_line, ...
                    sprintf('%s assigns task_name inside the try block', relative_path));
            end
        end

        function testCatchHandlerGuardsTaskName(testCase)
        % Defence in depth: even if something clobbers the workspace again, the
        % catch block must not raise an undefined-variable error that masks the
        % failure it exists to report.
            for i = 1:numel(TestScheduledTaskScripts.ScriptFiles)
                relative_path = TestScheduledTaskScripts.ScriptFiles{i};
                lines = TestScheduledTaskScripts.read_lines(relative_path);

                catch_line = TestScheduledTaskScripts.find_line(lines, '^\s*catch\s+err\s*$');
                guard_line = TestScheduledTaskScripts.find_line(lines, ...
                    'exist\s*\(\s*''task_name''\s*,\s*''var''\s*\)');
                notify_line = TestScheduledTaskScripts.find_line(lines, ...
                    'notify_scheduled_task_failure\s*\(\s*task_name');

                testCase.verifyNotEmpty(catch_line, ...
                    sprintf('%s has no catch err block', relative_path));
                testCase.verifyNotEmpty(guard_line, ...
                    sprintf(['%s has no existence guard for task_name; an ' ...
                             'unhandled error would raise "Unrecognized function ' ...
                             'or variable ''task_name''" instead of reporting the ' ...
                             'real failure.'], relative_path));
                testCase.verifyGreaterThan(guard_line, catch_line, ...
                    sprintf('%s guards task_name before the catch block', relative_path));
                testCase.verifyNotEmpty(notify_line, ...
                    sprintf('%s never notifies with task_name', relative_path));
            end
        end

        function testTaskNameIsNonEmptyCharLiteral(testCase)
        % task_name feeds log_scheduled_task_event, the Slack alert title, and
        % the registry primary key, so it must be a real non-empty literal.
            for i = 1:numel(TestScheduledTaskScripts.ScriptFiles)
                relative_path = TestScheduledTaskScripts.ScriptFiles{i};
                lines = TestScheduledTaskScripts.read_lines(relative_path);
                joined = strjoin(lines, newline);

                tokens = regexp(joined, 'task_name\s*=\s*''([^'']*)''', 'tokens');
                testCase.verifyNotEmpty(tokens, ...
                    sprintf('%s has no literal task_name assignment', relative_path));

                for t = 1:numel(tokens)
                    testCase.verifyNotEmpty(strtrim(tokens{t}{1}), ...
                        sprintf('%s assigns an empty task_name', relative_path));
                end

                % Every literal assignment in one script must agree, or the
                % catch-block fallback would report a different task than the
                % one that actually failed.
                values = cellfun(@(t) t{1}, tokens, 'UniformOutput', false);
                testCase.verifyEqual(numel(unique(values)), 1, ...
                    sprintf(['%s assigns conflicting task_name values (%s); the ' ...
                             'fallback must match the real task name.'], ...
                             relative_path, strjoin(unique(values), ', ')));
            end
        end

        function testTaskNamesAreUniqueAcrossScripts(testCase)
        % Each nightly task needs its own identifier, since the registry and
        % the Slack alerts key off it.
            names = cell(1, numel(TestScheduledTaskScripts.ScriptFiles));
            for i = 1:numel(TestScheduledTaskScripts.ScriptFiles)
                lines = TestScheduledTaskScripts.read_lines(TestScheduledTaskScripts.ScriptFiles{i});
                tokens = regexp(strjoin(lines, newline), 'task_name\s*=\s*''([^'']*)''', 'tokens', 'once');
                names{i} = tokens{1};
            end
            testCase.verifyEqual(numel(unique(names)), numel(names), ...
                sprintf('Copy scripts share task names: %s', strjoin(names, ', ')));
        end

        function testCronWrapperPausesErrorTrapForStartupFiles(testCase)
        % call_u19_night_cronjob.sh sources the Python repo's
        % cron_failure_handler.sh (set -E -e plus an ERR trap). A harmless
        % nonzero status in u19prod's .bashrc (`killall ssh-agent` with no
        % agent running) then aborted the nightly populate, so the startup
        % files must be sourced between cron_failure_pause and
        % cron_failure_resume (U19-pipeline-matlab#88).
            lines = TestScheduledTaskScripts.read_lines( ...
                fullfile('scripts', 'call_u19_night_cronjob.sh'));
            handler = TestScheduledTaskScripts.find_line(lines, '^source .*cron_failure_handler\.sh');
            pause = TestScheduledTaskScripts.find_line(lines, '^cron_failure_pause\s*$');
            resume = TestScheduledTaskScripts.find_line(lines, '^cron_failure_resume\s*$');
            testCase.assertNotEmpty(handler, 'The wrapper no longer sources cron_failure_handler.sh.');
            testCase.assertNotEmpty(pause, 'The wrapper never calls cron_failure_pause.');
            testCase.assertNotEmpty(resume, 'The wrapper never calls cron_failure_resume.');
            testCase.verifyLessThan(handler, pause);
            testCase.verifyLessThan(pause, resume);
            hits = regexp(lines, '^\s*(source|\.)\s+\S*\.bash(rc|_profile)', 'once');
            startup = find(~cellfun(@isempty, hits));
            testCase.verifyNumElements(startup, 2);
            for i = startup
                testCase.verifyTrue(pause < i && i < resume, sprintf( ...
                    ['call_u19_night_cronjob.sh line %d sources a startup file ' ...
                     'while the cron failure trap is active.'], i));
            end
        end


        function testCronWrapperWorksWithOldFailureHandler(testCase)
        % cron_failure_pause/resume exist only in cron_failure_handler.sh from
        % U19-pipeline-python#235 on. With an older prod Python checkout the
        % wrapper died with "cron_failure_pause: command not found" (exit 127)
        % before populate ran, so it defines them when they are missing.
            lines = TestScheduledTaskScripts.read_lines( ...
                fullfile('scripts', 'call_u19_night_cronjob.sh'));
            fallback = TestScheduledTaskScripts.find_line(lines, '^\s*cron_failure_pause\(\)');
            first_call = TestScheduledTaskScripts.find_line(lines, '^cron_failure_pause\s*$');
            testCase.assertNotEmpty(fallback, ...
                'The wrapper has no fallback cron_failure_pause for older handlers.');
            testCase.verifyNotEmpty(TestScheduledTaskScripts.find_line(lines, '^\s*cron_failure_resume\(\)'), ...
                'The wrapper has no fallback cron_failure_resume for older handlers.');
            guard = TestScheduledTaskScripts.find_line(lines, '^if ! declare -F cron_failure_pause\s');
            testCase.assertNotEmpty(guard, ...
                'The fallback cron_failure_pause is not guarded by declare -F, so it replaces the handler''s.');
            testCase.verifyLessThan(guard, fallback);
            testCase.verifyLessThan(fallback, first_call);
        end

        function testPullsCleanUpAutostashConflicts(testCase)
        % The nightly pulls use --autostash so harmless local edits on the
        % prod checkouts survive a pull. When a stashed edit clashes with
        % upstream, git leaves conflict markers in the file and still exits 0,
        % and MATLAB then ran on the broken files. After the pull, conflicted
        % files are put back to the pulled version (the edit stays in the
        % stash) and the problem is reported.
            checks = { ...
                fullfile('scripts', 'call_u19_night_cronjob.sh'), ...
                    '^\s*if ! cd "\$dir" \|\| ! git pull --autostash; then'; ...
                fullfile('scripts', 'startup_virtual_machine.m'), ...
                    '^\s*\[status,info\] = system\(''git (--no-pager )?pull --autostash[^'']*''\);'};
            for i = 1:size(checks, 1)
                lines = TestScheduledTaskScripts.read_lines(checks{i, 1});
                pull = TestScheduledTaskScripts.find_line(lines, checks{i, 2});
                testCase.assertNotEmpty(pull, sprintf('%s no longer pulls with --autostash.', checks{i, 1}));
                after = lines(pull+1:end);
                find_conflicts = TestScheduledTaskScripts.find_line(after, 'git (--no-pager )?diff .*--diff-filter=U');
                restore = TestScheduledTaskScripts.find_line(after, 'git (--no-pager )?checkout HEAD --');
                testCase.verifyNotEmpty(find_conflicts, sprintf( ...
                    '%s doesn''t look for files left conflicted by the autostash.', checks{i, 1}));
                testCase.verifyNotEmpty(restore, sprintf( ...
                    '%s doesn''t restore files left conflicted by the autostash.', checks{i, 1}));
            end
        end

        function testStartupGitCallsNeverWaitForInput(testCase)
        % On Linux, MATLAB's system() runs commands on a pseudo-terminal
        % (matlab_helper), so git thinks it is interactive. Under cron TERM is
        % unset, and `git diff` started less, which stopped at "Press RETURN to
        % continue" and hung the 04:00 nightly populate before it connected
        % (MATLAB -> matlab_helper -> git diff --name-only --diff-filter=U ->
        % less). Every git call startup_virtual_machine.m makes must turn the
        % pager off, and the pull must not open an editor for a merge message.
            lines = TestScheduledTaskScripts.read_lines( ...
                fullfile('scripts', 'startup_virtual_machine.m'));
            n_git = 0;
            for i = 1:numel(lines)
                code = regexprep(lines{i}, '^\s*%.*$', '');
                commands = regexp(code, 'system\(''([^'']*)''\)', 'tokens');
                for c = 1:numel(commands)
                    command = commands{c}{1};
                    calls = regexp(command, '(?<![\w-])git\s+(\S+)', 'tokens');
                    for g = 1:numel(calls)
                        n_git = n_git + 1;
                        testCase.verifyEqual(calls{g}{1}, '--no-pager', sprintf( ...
                            ['startup_virtual_machine.m line %d runs "%s" without ' ...
                             '--no-pager; under cron it can start less and hang.'], ...
                            i, command));
                    end
                    if ~isempty(regexp(command, '(?<![\w-])git\s+(--no-pager\s+)?pull\>', 'once'))
                        testCase.verifyNotEmpty(regexp(command, '\s--no-edit\>', 'once'), sprintf( ...
                            ['startup_virtual_machine.m line %d pulls without --no-edit; ' ...
                             'a merge would open an editor and hang.'], i));
                    end
                end
            end
            testCase.verifyGreaterThan(n_git, 0, ...
                'startup_virtual_machine.m no longer calls git through system().');
        end
    end
end
