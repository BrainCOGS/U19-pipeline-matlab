
%Startup script for cluster machines 

curr_dir = pwd;
u19_pipeline_dir = fileparts(fileparts(mfilename('fullpath')));
dj_lib_dir = fullfile(fileparts(u19_pipeline_dir), 'datajoint_matlab_libs');
virmen_dir = fullfile(fileparts(u19_pipeline_dir), 'ViRMEn');

addpath (genpath(fullfile(virmen_dir)));
rmpath  (genpath(fullfile(virmen_dir, '.git')));

%Try to pull latest changes on repo. --autostash keeps local edits across the
%pull. If a stashed edit clashes with upstream, git leaves conflict markers and
%still succeeds, so the conflicted files are put back to the pulled version
%(the edits stay in git stash) instead of running with conflict markers.
%On Linux, system() runs commands on a pseudo-terminal, so git thinks it is
%interactive. Under cron TERM is unset and a paged `git diff` sat forever at
%less's "Press RETURN to continue" (#118). Every git call here therefore uses
%--no-pager, and the pull uses --no-edit so a merge never opens an editor.
cd(u19_pipeline_dir);
try
    [status,info] = system('git --no-pager pull --autostash --no-edit');
    if status ~= 0
        warning('git pull --autostash failed (status %d), using the checked-out code:\n%s', status, info)
    end
    [~, conflicted] = system('git --no-pager diff --name-only --diff-filter=U');
    if ~isempty(strtrim(conflicted))
        system('git --no-pager diff -z --name-only --diff-filter=U | xargs -0 git --no-pager checkout HEAD --');
        system('git --no-pager reset -q');
        warning('Local edits conflicted with the pull in:\n%s\nThey were reset to the pulled version; the edits are kept in git stash.', conflicted)
    end
catch err
    displayException(err);
    warning('Pulling latest changes was not possible')
end


%Add to path all neded libraries
addpath (genpath(fullfile(u19_pipeline_dir)));
rmpath  (genpath(fullfile(u19_pipeline_dir, '.git')));


if ispc
    addpath (genpath(fullfile(dj_lib_dir, 'mym', 'distribution', 'mexw64')));
elseif ismac
    addpath (genpath(fullfile(dj_lib_dir, 'mym', 'distribution', 'mexmaci64')));
else
    addpath (genpath(fullfile(dj_lib_dir, 'mym', 'distribution', 'mexa64')));
end

addpath (genpath(fullfile(dj_lib_dir, 'datajoint-matlab')));
rmpath  (genpath(fullfile(dj_lib_dir, 'datajoint-matlab', '.git')));

addpath (genpath(fullfile(dj_lib_dir, 'GHToolbox')));
rmpath  (genpath(fullfile(dj_lib_dir, 'GHToolbox', '.git')));

addpath (genpath(fullfile(dj_lib_dir, 'compareVersions')));
rmpath  (genpath(fullfile(dj_lib_dir, 'compareVersions', '.git')));

rmpath  (genpath(fullfile(dj_lib_dir, 'datajoint-matlab', 'mym')));


% Try to connect to DB
if isfile('dj_local_conf.json')
    dj.config.load();
    conf = dj.config;
    setenv('DB_PREFIX', conf.custom.databasePrefix);
    cd(curr_dir);
    dj.conn();
else
    cd(curr_dir)
    error('Configuration file not found, run dj_initial_conf')
end


