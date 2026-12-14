CUDA Project

- team of 2 students

Topic:

Problem from Laboratory 1 – for a maximum grade = 9

Problem from Laboratory 2 – for a maximum grade =10

Observation: You have to consider only the problem specified at Laboratory 1 and not the

requirements related to data distributions. For CUDA data distribution should be done in a variant

oriented on CUDA programming style – it is possible to create as many threads as the elements to

be computed. When this number becomes very large, some aggregation is possible and

recommended, but in general, we need a large number of threads for an efficient CUDA

implementation.

Delivery deadline - week 12.

 

 

Laboratory 1: Applying a Convolution Matrix

Working time: 2 weeks (deadline – week 4)

Many image filters use the convolution operation based on a convolution matrix. Simply put,

convolution is the treatment applied to a matrix F of size n x m (which can represent an

image represented by pixels) through another matrix called the convolution matrix - C.

Most of the time, convolution matrices of size 3x3 or 5x5 are used. Generalizing, we can

consider a convolution matrix of size kxk where k is an odd number.

By applying convolution, each element of the initially given matrix is modified.

First we can consider the case where the convolution result is stored in a new matrix V of

the same dimensions as the initial matrix F (nxm).

Example for a 3x3 convolution matrix C (k=3) applied to a given 5x5 matrix F

(m=5, n=5)

The calculation performed for the element marked in red with the value 50 is as follows:

(40*0)+(42*1)+(46*0) + (46*0)+(50*0)+(55*0) + (52*0)+(56*0)+(58*0) = 42

Generalizing and considering that a new matrix results from applying convolution, which

we denote by V, we can express the calculation performed with a 3x3 convolution matrix as

follows:

v[i,j] =

f[i,j] * c[1,1] +

f[i-1,j] * c[0,1] +

f[i,j-1] * c[1,0] +

f[i-1,j-1] * c[0,0] +

f[i+1,j] * c[2,1] +

f[i,j+1] * c[1,2] +

f[i+1,j+1] * c[2,2]

where 0 <= i < n and 0 <= j < m.

It is considered that the initial matrix is virtually bordered with elements equal to the

boundary elements. Thus: f[-1,j]=f[0,j], f[n,j]=f[n-1,j], f[i,-1]=f[i,0], f[i,m]=f[i,m-1], f[-1,-

1]=f[0,0], f[-1,m]=f[0,m-1], f[n,-1]=f[n-1,0], f[n,m]=f[n-1,m-1].

ASSIGNMENT:

Given a matrix F(n,m) and a convolution matrix C(k,k), calculate the resulting matrix V(n,m)

obtained by applying convolution with matrix C on matrix F.

• Sequential program

• Parallel program: use p threads for the calculation.

Objective: The most balanced and efficient distribution of calculations across threads!

For dividing computational tasks, geometric decomposition (data distribution) will be

used with the following 2 variants:

1. Horizontal (multiple rows allocated to a thread)

2. Vertical (multiple columns allocated to a thread)

Extra points (2 points for each extra variant added to the Lab1 grade) for the following

variants:

• Block – submatrices allocated to a thread (division is done both horizontally and

vertically)

• Distribution based on a delta distribution function by which a thread with index t is

assigned a subset of indices from the matrix:

delta : N x M -> P, N={0,1,2...n-1}, M={0,1,2...m-1}, P={0,1,2...p-1}

delta(i,j) = t, 0 <= i < n, 0 <= j < m

Testing will be done by defining the distribution function to obtain:

- Linear distribution (adjacent indices assigned to the same thread) or

- Cyclic distribution (with step equal to p).

Implementation Details:

• Input data is read from an input file named "MatrixF.txt ", “ConvolutionM.txt”

• The files must be created beforehand by adding randomly generated numbers.

• All runs (10 executions) must be executed using the same input files.

• Verification of the output file against the output file obtain for the sequential variant

should be done for each of the 10 executions!

• Output data: “output.txt” – a file containing the result matrix.

• Implementation languages:

- Java

- C++ (at least C++11)

* matrices allocated statically (int f[MAX][MAX])

* matrices allocated dynamically (new...)

• Direct use of threads (explicit creation) => Executors are NOT allowed.

Testing:

Measure the execution time only for the computation! Do not include in the execution time

the time needed for reading and writing.

Test cases:

• n = m = 10 and k = 3; p = 4

• n = m= 1000 and k = 3; p = 2, 4, 8, 16

• n = 10, m = 10000 and k = 5; p = 2, 4, 8, 16

• n = 10000, m = 10 and k = 5; p = 2, 4, 8, 16

• n = 10000, m = 10000 and k = 5; p = 2, 4, 8, 16

Performance Documentation:

For each of the test variants resulting from different implementations and different test

data, analyze performance using tables similar to the ones shown below. These tables must

be added to the documentation!

Java:

Matrix Type Nr threads Execution Time Speedup

(Tseq/Tpar)

C++

Matrix Type Allocation Type Nr threads Execution Time Speedup

(Tseq/Tpar)

Observations:

• Each test must be repeated 10 times, and the arithmetic mean of the 10 runs is considered

for evaluation.

• For each variant (sequential, parallel), use the same input files.

• Follow the recommendations in the "Testing" and "Correctness Verification" files.

Analysis:

• Compare performance for each case – sequential versus parallel and parallel variants

against each other.

• Compare execution times obtained with the Java implementation versus the C++

implementation.

• Compare the two allocation variants for the C++ implementation.

• The analysis must be highlighted in the documentation.

For each matrix size extract the best variant from the performance point of view.

 

 

Laboratory 2

Consider the problem from Laboratory 1 with the following modification:

A program is required to ensure the following postcondition:

Postcondition: The initial matrix contains the filtered image.

Constraint: NO other result matrix and no temporary matrix may be allocated!

Only temporary vectors can be used, for which the space complexity fits within

O(n) .

Note: For the sequential implementation as well, it will be necessary to use

temporary auxiliary vectors.

Objective: Optimization of space complexity while achieving high performance.

Input data is read from an input file named "date.txt" (the file must be created

beforehand by adding randomly generated numbers).

The result is saved in an output.txt file.

Implementation

a) Java

b) C++ (at least C++11)

Compared to Laboratory 1, only the following are required:

Line-based distribution

Kernel of size k = 3

Dynamic allocation for C++

Testing: Measure the execution time for

N = M = 10 and n = m = 3 ; p = 2 + sequential execution

N = M = 1000 and n = m = 3 ; p = 2, 4, 8, 16 + sequential execution

N = 10000 , M = 10000 and n = m = 3 ; p = 2, 4, 8, 16 + sequential execution

Notes:

Each test must be repeated 10 times, and the evaluation of the execution time is

considered to be the arithmetic mean of the 10 runs.

For each execution (out of the 10) of each test case, use the same input file and

verify correctness by comparing it with the output file obtained from the sequential

execution.

Analysis:

Compare the performance for each case!

Compare the times obtained with the Java implementation versus the C++

implementation.

Evaluate the space complexity.

Deadline:

Week 5

 

Correctness Verification

To ensure an acceptable level of probability for the correctness of parallel implementations, it is necessary that for EVERY EXECUTION (the 10 executions from each test), it is verified that the result (output file) is identical to the result (output file) of the sequential execution obtained with the same input data (input file).
To perform these verifications, it is mandatory that data is always loaded from an input file, and for verifying the results, a function must be used to check that two output files have the same content.

 

Laboratory Activity Organization

Important Rule:
To ensure fairness, students must confirm that they assume the following agreement:
Student Agreement:
• The answers and programs corresponding to the received assignments are the result of my own work.
• I will not distribute the solutions to the given assignments to any other student.
• I will not engage in activities that could incorrectly improve my course-associated results or affect the results of other colleagues.
• If I fail to comply with the previous requirements, I understand to assume the consequences which, depending on severity, can be:
  - Grade 0 for the laboratory

Organization of Semi-Groups
Semi-groups are formed strictly by dividing the corresponding alphabetical list into 2 equal parts. Exceptions could be allowed iff there are overlapping classes.
Students in extension are distributed uniformly across all groups.
Laboratory Assignment Submissions:
Assignments’ themes will be uploaded on the MS Teams platform in the course team (Files section). Explanations and other specific requirements may be given during the laboratory!
Laboratory assignments must be submitted by the indicated deadline; a maximum of 2 delays are allowed with a penalty of 2 points each (maximum grades: 10, 8, and 6).
For projects, there is a single submission deadline. Unsubmitted laboratories are graded with 0.
A maximum of 2 laboratory assignments can be submitted in a single lab session, giving priority to the current laboratory submission. Late laboratories are accepted only as time permits!!!
Each laboratory assignment must be obligatorily accompanied by documentation containing: 
    • requirements analysis (topic, requirements, constraints, etc.), 
    • design (data structures, thread partitioning, classes, functions, relations, along with their specification), 
    • implementation details, 
    • test cases, and 
    • results analysis. 
The documentation must be in digital format and uploaded along with the program source code.
For each submitted program, correctness verification must be performed according to the strategy described in the <Verificarea corectitudinii.docx> file, and performance testing according to the strategy described in the <Testarea performantei.docx> file.
Submitting a laboratory means:
• execution presentation
• code presentation
• answers to questions regarding the code
• uploading source code along with documentation (in "MS Teams=>Assignments")

Archives are NOT uploaded! ONLY source code and documentation are uploaded! A laboratory cannot be submitted without complete documentation! The code must contain enough comments to be understood!
The grade for each submitted assignment will be calculated based on the following criteria:
• correctness / fulfillment of requirements
• efficiency / performance
• structure / design
• testing
• documentation
• presentation
IMPORTANT: If a student cannot explain the code corresponding to the submitted laboratory, then the laboratory is graded with 0 and the submission cannot be repeated!
"In-class" Laboratories
Alternating with the submission of homework received during lab hours, collaborative programming writing activities will also take place. During these hours, solving the problem within the allocated laboratory time will be required, with each student having the obligation to upload the source code of their own created program at the end of the lab (in "MS Teams=>Assignments"). Grading (NS) is based on active participation in program writing (max 2 points) and uploading in the corresponding assignment one's own program at the end (max 3 points). The NS grade will be obtained from the final average of these scores multiplied by 2.
Project
At the end of the semester, two projects will be carried out consisting of
P1- creating a client-server application optimized by using parallel programming.. 
P2 – CUDA project
The projects are done in teams of two students.
Work Plan:
Week	Lab Type	Assignment	Submission 1 (10)	Submission 2 (8)	Submission 3 (6)
S1	Organization
L0	Lab0			
S2	Delivery+
InClass1	Lab1	Lab0		
S3	Delivery+
InClass2	Lab2		Lab0	
S4	delivery- analysis		Lab1		Lab0
S5	delivery-  - analysis	Lab3	Lab2	Lab1	
S6	InClass3				
S7	delivery- - analysis	Lab4	Lab3	Lab2	Lab1

S8	delivery- - analysis	Lab5	Lab4	Lab3
	Lab2
S9	Test MPI				
S10	delivery- analysis	CUDA Project	Lab5	Lab4	Lab3
S11	delivery- analysis	Client-Server Project		Lab5	Lab 4
S12	delivery- analysis		CUDA Project		Lab5
S13	delivery- analysis		Client-server project		
S14	Practical exam				

Laboratories cannot be submitted during the exam session and retake session (sesiunea de restanțe).
The practical exam will be in the last week of the semester during the laboratory class.

 

 

Performance Testing

Each program created for the laboratory must be tested for performance based on the following rules:

1. Each program (variant) is executed at least 10 times, and the execution time is measured. The average of the execution times will be considered as the performance result.

2. Depending on the requirements, the execution time of the entire program and, optionally, of specific sections within the program will be measured; rule 1 applies to all of them.

3. For all laboratories, a sequential implementation must also be considered, against which the performance of the various parallelized variants will be reported.

4. To facilitate testing, scripts should be used that automatically run a program multiple times and save the execution time for each run into a file (e.g., .csv). Examples of such scripts can be found in the “Testing scripts” directory.

5. It is unacceptable to have a program call a function 10 times internally and measure the execution time of each individual call!