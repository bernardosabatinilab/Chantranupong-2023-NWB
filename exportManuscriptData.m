function exportManuscriptData()
% exportManuscriptData - Parse manuscript Source Data Excel and export NWB files.
%
% Reads the Source data_manuscript.xlsx file, parses all figure sheets to
% collect (mouse, session) pairs with their channel/virus metadata, finds
% the corresponding processed_*.mat files, and calls exportProcessedToNWB
% for each session. Output NWB files are organized into per-figure
% subfolders. Sessions appearing in multiple figures are exported once and
% symlinked into additional figure folders.
%
% Usage:
%   exportManuscriptData()

%% ---- Configuration ----

excelPath = '/Users/bernardo/HMS Dropbox/Bernardo Sabatini/2ABT_data_bernardo/test/Source data_manuscript.xlsx';
dataDir   = '/Users/bernardo/HMS Dropbox/Bernardo Sabatini/2ABT_data_bernardo/test';
nwbBaseDir = fullfile(dataDir, 'nwb');

% Figure sheets to process and their output folder names
sheetNames  = {'Fig 1', 'Fig 2', 'Fig 3', 'Fig 4', 'Fig 5', ...
               'ED Fig 3', 'ED Fig 10', 'ED Fig 12', 'ED Fig16'};
folderNames = {'Fig1', 'Fig2', 'Fig3', 'Fig4', 'Fig5', ...
               'EDFig3', 'EDFig10', 'EDFig12', 'EDFig16'};

% Virus code to sensor name mapping
% Virus code to sensor name mapping (integer part only; decimal is batch number)
virusMap = containers.Map('KeyType', 'char', 'ValueType', 'char');
virusMap('277')    = 'dlight1.1';
virusMap('279')    = 'Ach3.0';
virusMap('333')    = 'rDAh';
virusMap('335')    = 'jRcamp1b';
virusMap('356')    = 'retrojRcamp1b';
virusMap('298')    = 'Ach3.0 dead mutant';
virusMap('278')    = 'dlight1.1 dead mutant';
virusMap('353')    = 'retro tetanus';
virusMap('349')    = 'retro mCherry';
virusMap('334')    = 'DA3.0';
virusMap('100')    = 'rDAm';
virusMap('301')    = 'DIO tetanus mCh';
virusMap('222')    = 'DIO tetanus YFP';
virusMap('336')    = 'SIO-tetanus mCh';
virusMap('304')    = 'DIO mcherry';
virusMap('323')    = 'glutamate sensor';
virusMap('398')    = 'retro Gcamp8s';
virusMap('399')    = 'retro Gcamp8m';
virusMap('stGtACR2') = 'stGtACR2';

% Channel numbers and the column order in Excel:
%   Columns D-K are: Ch5_virus, Ch5_dil, Ch6_virus, Ch6_dil,
%                    Ch1_virus, Ch1_dil, Ch2_virus, Ch2_dil
channelOrder = [5, 6, 1, 2];  % matches Excel column pairs D/E, F/G, H/I, J/K

%% ---- Step 1: Parse all figure sheets ----
% We collect rows into a master cell array, then build a table.

allRows = {};  % each row: {mouse, session, genotype, figure, ch5_virus, ch5_dil, ch6_virus, ch6_dil, ch1_virus, ch1_dil, ch2_virus, ch2_dil, leftFiber, rightFiber}

fprintf('=== Parsing Excel: %s ===\n', excelPath);

for s = 1:length(sheetNames)
    sheetName = sheetNames{s};
    figName   = folderNames{s};

    fprintf('  Reading sheet: "%s" -> %s\n', sheetName, figName);

    try
        raw = readcell(excelPath, 'Sheet', sheetName);
    catch ME
        fprintf('    WARNING: Could not read sheet "%s": %s\n', sheetName, ME.message);
        continue;
    end

    if size(raw, 1) < 2
        fprintf('    WARNING: Sheet "%s" has no data rows.\n', sheetName);
        continue;
    end

    % Skip header row (row 1). Data starts at row 2.
    currentMouse = '';

    for r = 2:size(raw, 1)
        % Column A: Mouse ID (may be missing/empty for subsequent sessions)
        mouseVal = raw{r, 1};
        mouseIsValid = false;
        try
            if ~any(ismissing(mouseVal)) && ~isempty(mouseVal)
                mouseIsValid = true;
            end
        catch
            if ~isempty(mouseVal)
                mouseIsValid = true;
            end
        end
        if mouseIsValid
            if isnumeric(mouseVal)
                currentMouse = num2str(mouseVal);
            else
                currentMouse = strtrim(char(mouseVal));
            end
        end

        if isempty(currentMouse)
            continue;  % no mouse ID yet
        end

        % Column B: Session date
        sessionVal = raw{r, 2};
        try
            sessionEmpty = any(ismissing(sessionVal)) || isempty(sessionVal);
        catch
            sessionEmpty = isempty(sessionVal);
        end
        if sessionEmpty
            continue;  % no session date
        end
        if isnumeric(sessionVal)
            sessionStr = sprintf('%08d', sessionVal);
        else
            sessionStr = strtrim(char(sessionVal));
        end

        % Column C: Genotype
        genotypeVal = '';
        if size(raw, 2) >= 3 && ~cellIsMissing(raw{r, 3})
            genotypeVal = strtrim(char(string(raw{r, 3})));
        end

        % Columns D-K: virus codes and dilutions for Ch5, Ch6, Ch1, Ch2
        virusCodes = cell(1, 4);
        dilutions  = cell(1, 4);
        for ch = 1:4
            colVirus = 4 + (ch-1)*2;  % D=4->idx 4, F=6, H=8, J=10
            colDil   = colVirus + 1;

            if size(raw, 2) >= colVirus && ~cellIsMissing(raw{r, colVirus})
                val = raw{r, colVirus};
                if isnumeric(val)
                    % Use enough precision to capture codes like 279.4, 333.3
                    virusCodes{ch} = strtrim(num2str(val, '%.10g'));
                else
                    virusCodes{ch} = strtrim(char(val));
                end
            else
                virusCodes{ch} = '';
            end

            if size(raw, 2) >= colDil && ~cellIsMissing(raw{r, colDil})
                val = raw{r, colDil};
                if isnumeric(val)
                    dilutions{ch} = strtrim(num2str(val, '%.10g'));
                else
                    dilutions{ch} = strtrim(char(val));
                end
            else
                dilutions{ch} = '';
            end
        end

        % Columns L-M (12-13): LeftFiber_loc, RightFiber_loc
        leftFiber = '';
        if size(raw, 2) >= 12 && ~cellIsMissing(raw{r, 12})
            leftFiber = strtrim(char(string(raw{r, 12})));
        end
        rightFiber = '';
        if size(raw, 2) >= 13 && ~cellIsMissing(raw{r, 13})
            rightFiber = strtrim(char(string(raw{r, 13})));
        end

        % Store: mouse, session, genotype, figure, then 4x(virus, dil), leftFiber, rightFiber
        row = {currentMouse, sessionStr, genotypeVal, figName, ...
               virusCodes{1}, dilutions{1}, virusCodes{2}, dilutions{2}, ...
               virusCodes{3}, dilutions{3}, virusCodes{4}, dilutions{4}, ...
               leftFiber, rightFiber};
        allRows = [allRows; row]; %#ok<AGROW>
    end

    fprintf('    Found %d data rows in "%s".\n', ...
        sum(strcmp(cellfun(@(x) x, allRows(:,4), 'UniformOutput', false), figName)), sheetName);
end

if isempty(allRows)
    fprintf('ERROR: No data rows found in any sheet.\n');
    return;
end

fprintf('\nTotal rows parsed across all sheets: %d\n', size(allRows, 1));

%% ---- Step 2: Build unique (mouse, session) list with per-figure metadata ----
% sessionKey = "mouseID_sessionDate"
% For each unique session, track which figures it appears in and store the
% channel metadata from the FIRST occurrence (they should be identical
% across figures for the same session).

sessionKeys = cellfun(@(m,s) [m '_' s], allRows(:,1), allRows(:,2), ...
    'UniformOutput', false);

[uniqueKeys, firstIdx] = unique(sessionKeys, 'stable');
nSessions = length(uniqueKeys);

fprintf('Unique (mouse, session) pairs: %d\n', nSessions);

% For each unique session, collect figure list
sessionFigures = cell(nSessions, 1);     % cell array of figure folder names
sessionMouse   = cell(nSessions, 1);
sessionDate    = cell(nSessions, 1);
sessionGeno    = cell(nSessions, 1);
sessionVirusInfo = cell(nSessions, 4);   % virus code per channel (5,6,1,2)
sessionDilInfo   = cell(nSessions, 4);   % dilution per channel
sessionLeftFiber = cell(nSessions, 1);   % left fiber location
sessionRightFiber = cell(nSessions, 1);  % right fiber location

for i = 1:nSessions
    idx = firstIdx(i);
    sessionMouse{i} = allRows{idx, 1};
    sessionDate{i}  = allRows{idx, 2};
    sessionGeno{i}  = allRows{idx, 3};
    for ch = 1:4
        sessionVirusInfo{i, ch} = allRows{idx, 5 + (ch-1)*2};  % cols 5,7,9,11
        sessionDilInfo{i, ch}   = allRows{idx, 6 + (ch-1)*2};  % cols 6,8,10,12
    end
    sessionLeftFiber{i}  = allRows{idx, 13};
    sessionRightFiber{i} = allRows{idx, 14};

    % Collect all figures this session appears in
    matchIdx = strcmp(sessionKeys, uniqueKeys{i});
    figs = unique(allRows(matchIdx, 4));
    sessionFigures{i} = figs;
end

%% ---- Step 3: Validate session dates and flag suspicious ones ----

suspiciousSessions = {};
validMask = true(nSessions, 1);

for i = 1:nSessions
    dateStr = sessionDate{i};
    if length(dateStr) ~= 8
        fprintf('WARNING: Session %s_%s has unusual date length (%d chars). Skipping.\n', ...
            sessionMouse{i}, dateStr, length(dateStr));
        suspiciousSessions = [suspiciousSessions; ...
            {sessionMouse{i}, dateStr, 'unusual date length'}]; %#ok<AGROW>
        validMask(i) = false;
        continue;
    end

    % Try to parse MMDDYYYY
    mm = str2double(dateStr(1:2));
    dd = str2double(dateStr(3:4));
    yyyy = str2double(dateStr(5:8));

    if isnan(mm) || isnan(dd) || isnan(yyyy) || mm < 1 || mm > 12 || dd < 1 || dd > 31
        fprintf('WARNING: Session %s_%s has invalid date. Skipping.\n', ...
            sessionMouse{i}, dateStr);
        suspiciousSessions = [suspiciousSessions; ...
            {sessionMouse{i}, dateStr, 'invalid date'}]; %#ok<AGROW>
        validMask(i) = false;
        continue;
    end

    if yyyy > 2025 || yyyy < 2018
        fprintf('WARNING: Session %s_%s has suspicious year %d. Skipping.\n', ...
            sessionMouse{i}, dateStr, yyyy);
        suspiciousSessions = [suspiciousSessions; ...
            {sessionMouse{i}, dateStr, sprintf('suspicious year %d', yyyy)}]; %#ok<AGROW>
        validMask(i) = false;
    end
end

%% ---- Step 4: Build channelMetadata table ----
% The channelMetadata table is passed to exportProcessedToNWB. It has one
% row per (mouse, date, channel) combination with columns:
%   Mouse, Date, Channel, Sensor, Virus

metaRows = {};  % will become cell array of {Mouse, Date, Channel, Sensor, Virus, BrainRegion}

for i = 1:nSessions
    if ~validMask(i)
        continue;
    end

    mouseID = sessionMouse{i};
    dateStr = sessionDate{i};

    for ch = 1:4
        virusCode = sessionVirusInfo{i, ch};
        dilution  = sessionDilInfo{i, ch};
        channelNum = channelOrder(ch);

        if isempty(virusCode)
            continue;
        end

        % Look up sensor name from virus code
        sensorName = lookupSensor(virusCode, virusMap);

        % Build virus description string including dilution
        if ~isempty(dilution)
            virusDesc = sprintf('%s (dil: %s)', virusCode, dilution);
        else
            virusDesc = virusCode;
        end

        % Determine brain region from fiber location
        % Channels 5,6 are left hemisphere; channels 1,2 are right hemisphere
        if channelNum == 5 || channelNum == 6
            brainRegion = sessionLeftFiber{i};
        else
            brainRegion = sessionRightFiber{i};
        end
        if isempty(brainRegion)
            brainRegion = '';
        end

        metaRows = [metaRows; {mouseID, dateStr, channelNum, sensorName, virusDesc, brainRegion}]; %#ok<AGROW>
    end
end

if isempty(metaRows)
    channelMetadata = table([], [], [], [], [], [], ...
        'VariableNames', {'Mouse', 'Date', 'Channel', 'Sensor', 'Virus', 'BrainRegion'});
else
    channelMetadata = cell2table(metaRows, ...
        'VariableNames', {'Mouse', 'Date', 'Channel', 'Sensor', 'Virus', 'BrainRegion'});
    % Ensure Channel is numeric
    if iscell(channelMetadata.Channel)
        channelMetadata.Channel = cell2mat(channelMetadata.Channel);
    end
end

fprintf('\nBuilt channelMetadata table with %d rows.\n', height(channelMetadata));

%% ---- Step 5: Create output directories ----

if ~exist(nwbBaseDir, 'dir')
    mkdir(nwbBaseDir);
end
for f = 1:length(folderNames)
    figDir = fullfile(nwbBaseDir, folderNames{f});
    if ~exist(figDir, 'dir')
        mkdir(figDir);
    end
end

%% ---- Step 6: Export each unique session ----

nExported = 0;
nSkipped  = 0;
nMissing  = 0;
nFailed   = 0;
missingSessions = {};
failedSessions  = {};

for i = 1:nSessions
    if ~validMask(i)
        nSkipped = nSkipped + 1;
        continue;
    end

    mouseID = sessionMouse{i};
    dateStr = sessionDate{i};
    figures = sessionFigures{i};

    % Find the processed .mat file
    matFileName = sprintf('processed_%s_%s.mat', mouseID, dateStr);
    matPath = fullfile(dataDir, matFileName);

    % Also search in subdirectories if not found at top level
    if ~isfile(matPath)
        subDirs = dir(fullfile(dataDir, '*'));
        subDirs = subDirs([subDirs.isdir] & ~startsWith({subDirs.name}, '.'));
        found = false;
        for d = 1:length(subDirs)
            candidate = fullfile(dataDir, subDirs(d).name, matFileName);
            if isfile(candidate)
                matPath = candidate;
                found = true;
                break;
            end
        end
        if ~found
            nMissing = nMissing + 1;
            missingSessions = [missingSessions; ...
                {mouseID, dateStr, strjoin(figures, ', ')}]; %#ok<AGROW>
            continue;
        end
    end

    % Determine primary output directory (first figure folder)
    primaryFig = figures{1};
    primaryDir = fullfile(nwbBaseDir, primaryFig);

    % Expected NWB filename
    nwbFileName = sprintf('sub-%s_ses-%s_fiberphotometry.nwb', mouseID, dateStr);
    primaryNwbPath = fullfile(primaryDir, nwbFileName);

    % Skip if already exported
    if isfile(primaryNwbPath)
        fprintf('[%d/%d] Already exists: %s (skipping export)\n', i, nSessions, nwbFileName);
    else
        fprintf('[%d/%d] Exporting %s -> %s/%s\n', i, nSessions, matFileName, primaryFig, nwbFileName);

        try
            exportProcessedToNWB(matPath, ...
                'outputDir', primaryDir, ...
                'channelMetadata', channelMetadata, ...
                'sessionDescription', '2-armed bandit task with fiber photometry', ...
                'experimenter', {'Bernardo Sabatini'}, ...
                'lab', 'Sabatini Lab', ...
                'institution', 'Harvard Medical School');
        catch ME
            fprintf('  ERROR exporting %s: %s\n', matFileName, ME.message);
            nFailed = nFailed + 1;
            failedSessions = [failedSessions; ...
                {mouseID, dateStr, ME.message}]; %#ok<AGROW>
            continue;
        end
    end

    nExported = nExported + 1;

    % Create symlinks (or copies on Windows) in additional figure folders
    if length(figures) > 1
        for f = 2:length(figures)
            linkDir  = fullfile(nwbBaseDir, figures{f});
            linkPath = fullfile(linkDir, nwbFileName);

            if isfile(linkPath)
                continue;  % already exists
            end

            % Use symlink on macOS/Linux
            if isunix
                % Compute relative path from link directory to primary file
                cmd = sprintf('ln -s "%s" "%s"', primaryNwbPath, linkPath);
                [status, ~] = system(cmd);
                if status ~= 0
                    % Fallback to copy if symlink fails
                    copyfile(primaryNwbPath, linkPath);
                end
                fprintf('    Linked %s -> %s/%s\n', nwbFileName, figures{f}, nwbFileName);
            else
                copyfile(primaryNwbPath, linkPath);
                fprintf('    Copied %s -> %s/%s\n', nwbFileName, figures{f}, nwbFileName);
            end
        end
    end
end

%% ---- Step 7: Print summary report ----

fprintf('\n');
fprintf('========================================\n');
fprintf('  Export Summary\n');
fprintf('========================================\n');
fprintf('  Total unique sessions:   %d\n', nSessions);
fprintf('  Exported (or existing):  %d\n', nExported);
fprintf('  Skipped (bad date):      %d\n', nSkipped);
fprintf('  Missing processed file:  %d\n', nMissing);
fprintf('  Failed during export:    %d\n', nFailed);
fprintf('  Output directory:        %s\n', nwbBaseDir);
fprintf('========================================\n');

if ~isempty(suspiciousSessions)
    fprintf('\n--- Suspicious/Skipped Sessions ---\n');
    for i = 1:size(suspiciousSessions, 1)
        fprintf('  %s_%s : %s\n', suspiciousSessions{i,1}, ...
            suspiciousSessions{i,2}, suspiciousSessions{i,3});
    end
end

if ~isempty(missingSessions)
    fprintf('\n--- Missing Processed Files ---\n');
    for i = 1:size(missingSessions, 1)
        fprintf('  processed_%s_%s.mat  (figures: %s)\n', ...
            missingSessions{i,1}, missingSessions{i,2}, missingSessions{i,3});
    end
end

if ~isempty(failedSessions)
    fprintf('\n--- Failed Exports ---\n');
    for i = 1:size(failedSessions, 1)
        fprintf('  %s_%s : %s\n', failedSessions{i,1}, ...
            failedSessions{i,2}, failedSessions{i,3});
    end
end

fprintf('\nDone.\n');

end


%% ========================================================================
%  LOCAL HELPER FUNCTIONS
%  ========================================================================

function sensorName = lookupSensor(virusCode, virusMap)
% lookupSensor - Map a virus code string to a sensor name.
%   The part after the dot in numeric codes is a batch number and is ignored.
%   For example, '279.4', '279.1', '279.b', '279.B' all map to '279'.

    % Strip batch suffix: everything from the first dot onward
    dotIdx = strfind(virusCode, '.');
    if ~isempty(dotIdx)
        baseCode = virusCode(1:dotIdx(1)-1);
    else
        baseCode = virusCode;
    end

    % Try the base (integer) code
    if virusMap.isKey(baseCode)
        sensorName = virusMap(baseCode);
        return;
    end

    % Try exact match on the full code (for text-only codes like 'stGtACR2')
    if virusMap.isKey(virusCode)
        sensorName = virusMap(virusCode);
        return;
    end

    % If the code is itself a recognizable text name, use it directly
    if ~isempty(virusCode) && isnan(str2double(virusCode))
        sensorName = virusCode;
        return;
    end

    % Unknown virus code
    sensorName = sprintf('unknown (virus %s)', virusCode);
end


function tf = cellIsMissing(val)
% cellIsMissing - Check if a value from readcell is missing or empty.
%   Handles the various types readcell can return: <missing>, NaN, empty, etc.
    try
        tf = any(ismissing(val)) || isempty(val);
    catch
        tf = isempty(val);
    end
end
