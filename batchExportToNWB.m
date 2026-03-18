function results = batchExportToNWB(inputDir, options)
% batchExportToNWB - Convert all processed_*.mat files in a directory to NWB.
%
% Loops over matching .mat files and calls exportProcessedToNWB on each.
% Returns a summary table of successes and failures.
%
% Usage:
%   results = batchExportToNWB('/path/to/data/')
%   results = batchExportToNWB('/path/to/data/', outputDir='/path/to/nwb/')
%   results = batchExportToNWB('/path/to/data/', pattern='processed_WT*.mat')
%
% Inputs:
%   inputDir - directory containing processed_*.mat files
%
% Name-value options:
%   outputDir          - output directory for .nwb files (default: inputDir/nwb/)
%   pattern            - glob pattern for .mat files (default: 'processed_*.mat')
%   channelMetadata    - table passed through to exportProcessedToNWB
%   subjectMetadata    - table passed through to exportProcessedToNWB
%   sessionDescription - passed through to exportProcessedToNWB
%   experimenter       - passed through to exportProcessedToNWB
%   lab                - passed through to exportProcessedToNWB
%   institution        - passed through to exportProcessedToNWB
%   stopOnError        - if true, stop on first error (default: false)
%
% Output:
%   results - table with columns: File, NWBPath, Success, Error

arguments
    inputDir char
    options.outputDir char = ''
    options.pattern char = 'processed_*.mat'
    options.channelMetadata = []
    options.subjectMetadata = []
    options.sessionDescription char = '2-armed bandit task with fiber photometry'
    options.experimenter cell = {''}
    options.lab char = 'Sabatini Lab'
    options.institution char = 'Harvard Medical School'
    options.stopOnError logical = false
end

%% Find files
files = dir(fullfile(inputDir, options.pattern));
nFiles = length(files);

if nFiles == 0
    fprintf('No files matching "%s" found in %s\n', options.pattern, inputDir);
    results = table();
    return;
end

fprintf('Found %d files to convert.\n', nFiles);

%% Set up output directory
if isempty(options.outputDir)
    options.outputDir = fullfile(inputDir, 'nwb');
end
if ~exist(options.outputDir, 'dir')
    mkdir(options.outputDir);
    fprintf('Created output directory: %s\n', options.outputDir);
end

%% Process each file
fileNames = cell(nFiles, 1);
nwbPaths = cell(nFiles, 1);
successes = false(nFiles, 1);
errors = cell(nFiles, 1);

for i = 1:nFiles
    matPath = fullfile(files(i).folder, files(i).name);
    fileNames{i} = files(i).name;
    fprintf('\n[%d/%d] Processing %s...\n', i, nFiles, files(i).name);

    try
        nwbPath = exportProcessedToNWB(matPath, ...
            outputDir=options.outputDir, ...
            sessionDescription=options.sessionDescription, ...
            experimenter=options.experimenter, ...
            lab=options.lab, ...
            institution=options.institution, ...
            channelMetadata=options.channelMetadata, ...
            subjectMetadata=options.subjectMetadata);

        nwbPaths{i} = nwbPath;
        successes(i) = true;
        errors{i} = '';
    catch ME
        nwbPaths{i} = '';
        successes(i) = false;
        errors{i} = ME.message;
        fprintf('  ERROR: %s\n', ME.message);

        if options.stopOnError
            fprintf('Stopping on error (stopOnError=true).\n');
            break;
        end
    end
end

%% Build results table
results = table(fileNames, nwbPaths, successes, errors, ...
    'VariableNames', {'File', 'NWBPath', 'Success', 'Error'});

%% Print summary
nSuccess = sum(successes);
nFail = sum(~successes);
fprintf('\n=== Batch Export Summary ===\n');
fprintf('  Succeeded: %d / %d\n', nSuccess, nFiles);
if nFail > 0
    fprintf('  Failed:    %d / %d\n', nFail, nFiles);
    failIdx = find(~successes);
    for i = 1:length(failIdx)
        fprintf('    - %s: %s\n', fileNames{failIdx(i)}, errors{failIdx(i)});
    end
end
fprintf('  Output:    %s\n', options.outputDir);

end
