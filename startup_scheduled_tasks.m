parent_path = 'C:/Experiments';
projects_update = {'ViRMEn', 'U19-pipeline-matlab'};
pipeline_path = fullfile(parent_path, 'U19-pipeline-matlab');

% Update Virmen and pipeline projects
for i=1:length(projects_update)
    project_path = fullfile(parent_path, projects_update{i});


    if ~exist(project_path,'dir')
        error([project_path ...
            ' directory does not exist, please download the repository'])
    else
        cd(project_path);
        addpath(genpath(project_path));
        rmpath(genpath(fullfile(project_path, '.git')));

    end

end



tbxlist = com.mathworks.addons_toolbox.ToolboxManagerForAddOns().getInstalled();

%Add new mym
path = 'C:\Experiments\mym-mariadbconn';
mym_folder = fullfile(char(path), 'distribution', 'mexw64');
addpath(mym_folder);

%Add other toolboxes to path
toolbox_load = {'DataJoint', 'GHToolbox', 'compareVersions'};
for i =1:length(toolbox_load)
    idx = arrayfun(@(x)startsWith(x.getName(),toolbox_load{i}),tbxlist);
    folder = char(tbxlist(idx).getInstalledFolder());
    addpath(folder);
end

setenv('DB_PREFIX', 'u19_')
cd(pipeline_path)
try
    dj.config.load()
catch
end

%Check if external storage was set up, if not, set it.
if ~isfield(dj.config,'stores') || ~isfield(dj.config('stores'),'extstorage')
    dj_initial_conf()
end

% No database connection here: each copy script calls
% connect_scheduled_task_db itself, so the noDB copy (which needs no
% database) can still run when the connection fails.

% Clear only this script's own temporaries. A bare `clearvars` would wipe the
% entire caller workspace, because this is a script and shares the workspace
% of whatever invoked it -- that silently destroyed variables the nightly
% copy scripts set before calling here (e.g. task_name).
clearvars parent_path projects_update pipeline_path project_path i ...
    tbxlist path mym_folder toolbox_load idx folder;




