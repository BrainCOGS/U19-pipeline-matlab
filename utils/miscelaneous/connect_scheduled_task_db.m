function connect_scheduled_task_db(connect_fn)
% CONNECT_SCHEDULED_TASK_DB Connect a nightly scheduled task to the database.
%
%   connect_scheduled_task_db() opens the DataJoint connection with ViRMEn's
%   connect_tech, the rig tech account ViRMEn's startup uses, and records
%   success in scheduled_task_db_connected. Later dj.conn calls reuse it.
%
%   Without it, the first query makes dj.conn log in with the rig's
%   dj_local_conf.json (or DJ_USER/DJ_PASS). Rig sessions never use those
%   credentials, so they can be missing or placeholders, and the task fails
%   with mym's "Access denied" before copying anything.
%
%   connect_scheduled_task_db(connect_fn) calls connect_fn instead of
%   connect_tech; it must return 1 when connected. For tests.
%
%   Errors with connect_scheduled_task_db:ConnectTechMissing when connect_tech
%   is not on the path, and connect_scheduled_task_db:ConnectFailed when it
%   does not return 1.

if nargin < 1
    connect_fn = @connect_tech;
end

scheduled_task_db_connected(false);

try
    connected = connect_fn();
catch err
    if strcmp(err.identifier, 'MATLAB:UndefinedFunction') && ...
            contains(err.message, 'connect_tech')
        error('connect_scheduled_task_db:ConnectTechMissing', ...
            ['connect_tech is not on the MATLAB path. It is in the ViRMEn ' ...
             'repo (C:\\Experiments\\ViRMEn\\database\\connect_tech.p); check ' ...
             'that ViRMEn is checked out there.']);
    end
    rethrow(err);
end

if ~isequal(connected, 1)
    error('connect_scheduled_task_db:ConnectFailed', ...
        ['connect_tech could not connect to the database (it hides the ' ...
         'underlying error). Run connect_tech in MATLAB on this rig to see ' ...
         'whether the rig can reach the database. The nightly tasks do not ' ...
         'use the credentials in dj_local_conf.json.']);
end

scheduled_task_db_connected(true);
end
